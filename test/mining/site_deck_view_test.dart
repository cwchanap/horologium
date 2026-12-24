import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:horologium/game/resources/resource_type.dart';
import 'package:horologium/mining/mining_content.dart';
import 'package:horologium/mining/mining_grid.dart';
import 'package:horologium/mining/mining_state.dart';
import 'package:horologium/mining/mining_stockpile.dart';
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
  Map<MiningSiteId, SiteProgress>? sites,
  Set<MiningPlanetId>? unlockedPlanetIds,
  MiningPlanetId? activePlanetId,
  Map<ResourceType, int>? stock,
  Map<ResourceType, int?>? keep,
}) {
  final initial = MiningSave.initial(nowUtc: DateTime.utc(2026, 8, 26));
  return initial.copyWith(
    unlockedPlanetIds: unlockedPlanetIds,
    activePlanetId: activePlanetId,
    sites: sites == null ? null : {...initial.sites, ...sites},
    stock: stock == null ? null : {...initial.stock, ...stock},
    keep: keep == null ? null : {...initial.keep, ...keep},
  );
}

void main() {
  final content = MiningContentRegistry.stellarMining();
  final now = DateTime.utc(2026, 8, 26);
  final landingSite = content.site(MiningSiteId.landingBasin);
  final landingCell = firstPlayableCell(landingSite);
  final landingDepositIndex = landingSite.deposits.indexOf(
    uniqueAdjacentDeposit(deposits: landingSite.deposits, cell: landingCell)!,
  );
  final graniteCell = firstPlayableCell(
    content.site(MiningSiteId.graniteCrater),
  );

  test('projects active-planet totals and the four card states', () {
    final view = SiteDeckView.from(
      state: stateWith(
        sites: {
          MiningSiteId.landingBasin: progress(stage: MiningSiteStage.built),
          MiningSiteId.carbonRidge: progress(
            stage: MiningSiteStage.built,
            commissioned: true,
          ),
          MiningSiteId.graniteCrater: progress(
            stage: MiningSiteStage.built,
            commissioned: true,
            storedAmount: 3,
            rigs: [MiningRigPlacement(tier: RigTier.t1, cell: graniteCell)],
          ),
        },
      ),
      content: content,
      isBusy: false,
    );

    expect(view.activePlanetId, MiningPlanetId.homeworld);
    expect(view.commissionedCount, 2);
    expect(view.siteCount, 3);
    expect(view.totalCargo, 3);
    expect(view.totalCapacity, 1080);
    expect(view.projectedValue, 15);
    expect(view.totalRate, 0.15);
    expect(
      view.cards[MiningSiteId.landingBasin]!.state,
      MiningSiteCardState.available,
    );
    expect(
      view.cards[MiningSiteId.carbonRidge]!.state,
      MiningSiteCardState.idle,
    );
    expect(
      view.cards[MiningSiteId.graniteCrater]!.state,
      MiningSiteCardState.operational,
    );
    expect(view.cards[MiningSiteId.frozenBasin], isNull);
  });

  test('projects an uncommissioned prerequisite site as locked', () {
    final view = SiteDeckView.from(
      state: stateWith(),
      content: content,
      isBusy: false,
    );

    final card = view.cards[MiningSiteId.carbonRidge]!;
    expect(card.state, MiningSiteCardState.locked);
    expect(card.isBuilt, isFalse);
    expect(card.stage, MiningSiteStage.prospect);
    expect(card.stepCost, 40);
    expect(card.canStep, isTrue);
    expect(card.stepBlockedReason, isNull);
  });

  test('surfaces and builds site steps from the fresh save', () {
    final card = SiteDeckView.from(
      state: stateWith(),
      content: content,
      isBusy: false,
    ).cards[MiningSiteId.carbonRidge]!;
    expect(card.stage, MiningSiteStage.prospect);
    expect(card.stepCost, 40);
    expect(card.canStep, isTrue);
    expect(card.stepBlockedReason, isNull);
    expect(card.waitsForSite, isNull);
    expect(card.waitsForSurveyingLevel, isNull);
    expect(card.revealedYield, isNull);
    expect(card.unitSaleValue, 3);
  });

  test('shows the prerequisite gate and its cost on Granite Crater', () {
    final card = SiteDeckView.from(
      state: stateWith(),
      content: content,
      isBusy: false,
    ).cards[MiningSiteId.graniteCrater]!;
    expect(card.stage, MiningSiteStage.prospect);
    expect(card.stepCost, 100);
    expect(card.waitsForSite, MiningSiteId.carbonRidge);
    expect(card.waitsForSurveyingLevel, isNull);
    expect(card.stepBlockedReason, 'Build Carbon Ridge first.');
    expect(card.canStep, isFalse);
  });

  test('shows the build price and yield once Carbon Ridge is surveyed', () {
    final card = SiteDeckView.from(
      state: stateWith(
        sites: {
          MiningSiteId.carbonRidge: progress(stage: MiningSiteStage.surveyed),
        },
      ).copyWith(cash: 60),
      content: content,
      isBusy: false,
    ).cards[MiningSiteId.carbonRidge]!;
    expect(card.stage, MiningSiteStage.surveyed);
    expect(card.isBuilt, isFalse);
    expect(card.stepCost, 210);
    expect(card.revealedYield, 0.75);
    expect(card.waitsForSite, isNull);
    expect(card.waitsForSurveyingLevel, isNull);
    expect(card.stepBlockedReason, 'Need 210 cash.');
    expect(card.canStep, isFalse);
  });

  test('shows the first failing gate on a fresh Lunar Frontier', () {
    final view = SiteDeckView.from(
      state: stateWith(
        unlockedPlanetIds: {
          MiningPlanetId.homeworld,
          MiningPlanetId.lunarFrontier,
        },
        activePlanetId: MiningPlanetId.lunarFrontier,
        sites: {
          MiningSiteId.frozenBasin: progress(stage: MiningSiteStage.built),
        },
      ).copyWith(technology: const TechnologyLevels(surveying: 3), cash: 0),
      content: content,
      isBusy: false,
    );

    final helium = view.cards[MiningSiteId.heliumMare]!;
    expect(helium.waitsForSite, MiningSiteId.titaniumHighlands);
    expect(helium.waitsForSurveyingLevel, isNull);
    expect(helium.stepBlockedReason, 'Build Titanium Highlands first.');

    final titanium = view.cards[MiningSiteId.titaniumHighlands]!;
    expect(titanium.waitsForSite, isNull);
    expect(titanium.waitsForSurveyingLevel, 4);
    expect(titanium.stepBlockedReason, 'Requires Surveying 4.');
  });

  test('a surveyed card is gated only by busy and cash', () {
    MiningSiteCardView surveyedCard({
      required int cash,
      required bool isBusy,
      MiningSiteId siteId = MiningSiteId.carbonRidge,
    }) => SiteDeckView.from(
      state: stateWith(
        sites: {siteId: progress(stage: MiningSiteStage.surveyed)},
      ).copyWith(cash: cash),
      content: content,
      isBusy: isBusy,
    ).cards[siteId]!;

    final busy = surveyedCard(cash: 1000, isBusy: true);
    expect(busy.waitsForSite, isNull);
    expect(busy.waitsForSurveyingLevel, isNull);
    expect(busy.stepBlockedReason, 'Finishing previous action…');
    expect(busy.canStep, isFalse);

    final short = surveyedCard(cash: 209, isBusy: false);
    expect(short.waitsForSite, isNull);
    expect(short.waitsForSurveyingLevel, isNull);
    expect(short.stepBlockedReason, 'Need 210 cash.');
    expect(short.canStep, isFalse);
  });

  test('a surveyed Titanium Highlands ignores its Surveying requirement', () {
    final card = SiteDeckView.from(
      state:
          stateWith(
            unlockedPlanetIds: {
              MiningPlanetId.homeworld,
              MiningPlanetId.lunarFrontier,
            },
            activePlanetId: MiningPlanetId.lunarFrontier,
            sites: {
              MiningSiteId.frozenBasin: progress(stage: MiningSiteStage.built),
              MiningSiteId.titaniumHighlands: progress(
                stage: MiningSiteStage.surveyed,
              ),
            },
          ).copyWith(
            technology: const TechnologyLevels(surveying: 3),
            cash: 500000,
          ),
      content: content,
      isBusy: false,
    ).cards[MiningSiteId.titaniumHighlands]!;

    expect(card.stage, MiningSiteStage.surveyed);
    expect(card.stepCost, 210000);
    expect(card.waitsForSite, isNull);
    expect(card.waitsForSurveyingLevel, isNull);
    expect(card.stepBlockedReason, isNull);
    expect(card.canStep, isTrue);
  });

  test('shows the busy reason only on non-built cards', () {
    final view = SiteDeckView.from(
      state: stateWith(),
      content: content,
      isBusy: true,
    );

    for (final card in view.cards.values) {
      if (card.isBuilt) {
        expect(card.stepBlockedReason, isNull, reason: card.name);
        expect(card.canStep, isFalse, reason: card.name);
        expect(card.canEnter, isTrue, reason: card.name);
      } else {
        expect(card.canStep, isFalse, reason: card.name);
        expect(card.stepBlockedReason, 'Finishing previous action…');
      }
    }
  });

  test('scales the unit sale value by the relaunch multiplier', () {
    final card = SiteDeckView.from(
      state: stateWith().copyWith(relaunchCount: 1),
      content: content,
      isBusy: false,
    ).cards[MiningSiteId.carbonRidge]!;
    expect(card.unitSaleValue, 4.5);
  });

  test('reports a short cash reason for a survey below its price', () {
    final card = SiteDeckView.from(
      state: stateWith().copyWith(cash: 20),
      content: content,
      isBusy: false,
    ).cards[MiningSiteId.carbonRidge]!;
    expect(card.stepCost, 40);
    expect(card.stepBlockedReason, 'Need 40 cash.');
    expect(card.canStep, isFalse);
  });

  test('keeps card and site outputs immutable and busy', () {
    final view = SiteDeckView.from(
      state: MiningSave.initial(nowUtc: now),
      content: content,
      isBusy: true,
    );

    expect(view.isBusy, isTrue);
    expect(view.sites, hasLength(3));
    expect(view.sites.first.id, MiningSiteId.landingBasin);
    expect(
      () => view.cards[MiningSiteId.landingBasin] =
          view.cards[MiningSiteId.landingBasin]!,
      throwsUnsupportedError,
    );
    expect(() => view.sites.add(view.sites.first), throwsUnsupportedError);
  });

  test('carries the planet map asset and derives hasMap from it', () {
    final homeworld = SiteDeckView.from(
      state: stateWith(),
      content: content,
      isBusy: false,
    );
    expect(homeworld.mapAsset, 'assets/images/mining/maps/earth.png');
    expect(homeworld.hasMap, isTrue);

    final lunar = SiteDeckView.from(
      state: stateWith(
        unlockedPlanetIds: const {
          MiningPlanetId.homeworld,
          MiningPlanetId.lunarFrontier,
        },
        activePlanetId: MiningPlanetId.lunarFrontier,
      ),
      content: content,
      isBusy: false,
    );
    expect(lunar.mapAsset, isNull);
    expect(lunar.hasMap, isFalse);
  });

  group('cargo-full projection', () {
    test('flags an operational site at effective capacity as full', () {
      final view = SiteDeckView.from(
        state: stateWith(
          sites: {
            MiningSiteId.landingBasin: progress(
              stage: MiningSiteStage.built,
              commissioned: true,
              storedAmount: 900,
              rigs: [MiningRigPlacement(tier: RigTier.t1, cell: landingCell)],
            ),
          },
        ),
        content: content,
        isBusy: false,
      );

      final card = view.cards[MiningSiteId.landingBasin]!;
      expect(card.state, MiningSiteCardState.operational);
      expect(card.capacity, 900);
      expect(card.cargo, 900);
      expect(card.isCargoFull, isTrue);
    });

    test('keeps an otherwise-identical under-capacity site not full', () {
      final view = SiteDeckView.from(
        state: stateWith(
          sites: {
            MiningSiteId.landingBasin: progress(
              stage: MiningSiteStage.built,
              commissioned: true,
              storedAmount: 899,
              rigs: [MiningRigPlacement(tier: RigTier.t1, cell: landingCell)],
            ),
          },
        ),
        content: content,
        isBusy: false,
      );

      final card = view.cards[MiningSiteId.landingBasin]!;
      expect(card.state, MiningSiteCardState.operational);
      expect(card.isCargoFull, isFalse);
    });

    test('keeps a commissioned idle site with zero capacity not full', () {
      final view = SiteDeckView.from(
        state: stateWith(
          sites: {
            MiningSiteId.landingBasin: progress(
              stage: MiningSiteStage.built,
              commissioned: true,
            ),
          },
        ),
        content: content,
        isBusy: false,
      );

      final card = view.cards[MiningSiteId.landingBasin]!;
      expect(card.state, MiningSiteCardState.idle);
      expect(card.capacity, 0);
      expect(card.isCargoFull, isFalse);
    });
  });

  group('timeToFull', () {
    final rig = [MiningRigPlacement(tier: RigTier.t1, cell: landingCell)];
    final anchor = DateTime.utc(2026, 8, 26, 12);

    MiningSave saveFor(SiteProgress site, {DateTime? at}) => stateWith(
      sites: {MiningSiteId.landingBasin: site},
    ).copyWith(lastAccruedAtUtc: at ?? anchor);

    MiningSiteCardView landingBasin(
      SiteProgress site, {
      MiningContentRegistry? registry,
    }) => SiteDeckView.from(
      state: saveFor(site),
      content: registry ?? content,
      isBusy: false,
    ).cards[MiningSiteId.landingBasin]!;

    List<MineProgress> dryMines({int index = 0, DateTime? refillAtUtc}) => [
      for (var i = 0; i < MiningContentRegistry.minesPerSite; i++)
        if (i == index)
          MineProgress(
            remainingHp: 0,
            refillAtUtc: refillAtUtc,
            everExhausted: true,
          )
        else
          const MineProgress(),
    ];

    test('is exact for a partially filled operational card', () {
      final card = landingBasin(
        progress(
          stage: MiningSiteStage.built,
          commissioned: true,
          storedAmount: 45,
          rigs: rig,
        ),
        registry: MiningContentRegistry.stellarMining(maxMineHp: const {}),
      );
      expect(card.state, MiningSiteCardState.operational);
      expect(card.rate, 0.125);
      expect(card.timeToFull, const Duration(seconds: 6840));
    });

    test('is null for full, idle, available, and locked cards', () {
      expect(
        landingBasin(
          progress(
            stage: MiningSiteStage.built,
            commissioned: true,
            storedAmount: 900,
            rigs: rig,
          ),
        ).timeToFull,
        isNull,
      );
      expect(
        landingBasin(
          progress(stage: MiningSiteStage.built, commissioned: true),
        ).timeToFull,
        isNull,
      );
      final view = SiteDeckView.from(
        state: stateWith(),
        content: content,
        isBusy: false,
      );
      for (final card in view.cards.values.where(
        (card) => !card.isOperational,
      )) {
        expect(card.timeToFull, isNull, reason: card.name);
      }
      expect(
        view.cards.values.map((card) => card.state),
        containsAll([
          MiningSiteCardState.available,
          MiningSiteCardState.locked,
        ]),
      );
    });

    test('is null when no fill lands inside the 24h horizon', () {
      final card = landingBasin(
        progress(stage: MiningSiteStage.built, commissioned: true, rigs: rig),
        registry: eventMineContent,
      );
      expect(card.state, MiningSiteCardState.operational);
      expect(card.rate, 0.125);
      expect(card.timeToFull, isNull);
    });

    test('is null for a commissioned site with no rig', () {
      expect(
        landingBasin(
          progress(stage: MiningSiteStage.built, commissioned: true),
        ).timeToFull,
        isNull,
      );
    });

    test('keeps an all-dry staffed card operational at zero rate', () {
      final state = saveFor(
        progress(
          stage: MiningSiteStage.built,
          commissioned: true,
          storedAmount: 899,
          rigs: rig,
          mines: dryMines(
            index: landingDepositIndex,
            refillAtUtc: anchor.add(const Duration(hours: 1)),
          ),
        ),
      );
      final view = SiteDeckView.from(
        state: state,
        content: eventMineContent,
        isBusy: false,
      );
      final card = view.cards[MiningSiteId.landingBasin]!;

      expect(card.state, MiningSiteCardState.operational);
      expect(card.isOperational, isTrue);
      expect(card.cargo, 899);
      expect(card.capacity, 900);
      expect(card.rate, 0);
      expect(card.dryMineCount, 1);
      expect(card.idleRigCount, 1);
      expect(card.isCargoFull, isFalse);
      expect(view.sale.canSell, isTrue);
      expect(card.timeToFull, const Duration(hours: 7, seconds: 8));
      expect(
        nextStorageFull(eventMineContent, state)?.atUtc,
        anchor.add(const Duration(hours: 7, seconds: 8)),
      );
    });

    test('keeps an all-dry full card full and sellable', () {
      final state = saveFor(
        progress(
          stage: MiningSiteStage.built,
          commissioned: true,
          storedAmount: 900,
          rigs: rig,
          mines: dryMines(
            index: landingDepositIndex,
            refillAtUtc: anchor.add(const Duration(hours: 1)),
          ),
        ),
      );
      final view = SiteDeckView.from(
        state: state,
        content: eventMineContent,
        isBusy: false,
      );
      final card = view.cards[MiningSiteId.landingBasin]!;

      expect(card.state, MiningSiteCardState.operational);
      expect(card.rate, 0);
      expect(card.isCargoFull, isTrue);
      expect(card.timeToFull, isNull);
      expect(view.sale.canSell, isTrue);
    });

    test('counts dry mines that have no rig and keeps sale', () {
      final state = saveFor(
        progress(
          stage: MiningSiteStage.built,
          commissioned: true,
          storedAmount: 5,
          mines: dryMines(
            index: 0,
            refillAtUtc: anchor.add(const Duration(hours: 1)),
          ),
        ),
      );
      final view = SiteDeckView.from(
        state: state,
        content: eventMineContent,
        isBusy: false,
      );
      final card = view.cards[MiningSiteId.landingBasin]!;

      expect(card.state, MiningSiteCardState.idle);
      expect(card.dryMineCount, 1);
      expect(card.idleRigCount, 0);
      expect(card.cargo, 5);
      expect(card.timeToFull, isNull);
      expect(view.sale.canSell, isTrue);
      expect(nextStorageFull(eventMineContent, state), isNull);
    });

    test('caps the hourly projection at the 24h offline horizon', () {
      final state = saveFor(
        progress(
          stage: MiningSiteStage.built,
          commissioned: true,
          storedAmount: 899,
          rigs: rig,
          mines: dryMines(
            index: landingDepositIndex,
            refillAtUtc: anchor.add(const Duration(hours: 25)),
          ),
        ),
      );
      final view = SiteDeckView.from(
        state: state,
        content: eventMineContent,
        isBusy: false,
      );

      expect(view.cards[MiningSiteId.landingBasin]!.timeToFull, isNull);
      expect(nextStorageFull(eventMineContent, state), isNull);
    });

    test('does not mutate the save while projecting', () {
      final state = saveFor(
        progress(
          stage: MiningSiteStage.built,
          commissioned: true,
          storedAmount: 899,
          rigs: rig,
          mines: dryMines(
            index: landingDepositIndex,
            refillAtUtc: anchor.add(const Duration(hours: 1)),
          ),
        ),
      );
      final before = state.toJson();

      SiteDeckView.from(state: state, content: eventMineContent, isBusy: false);
      nextStorageFull(eventMineContent, state);

      expect(state.toJson(), before);
    });
  });

  group('nextStorageFull', () {
    final anchor = DateTime.utc(2026, 8, 26, 12);

    final t1 = [MiningRigPlacement(tier: RigTier.t1, cell: landingCell)];
    // Unlimited pockets keep the fill arithmetic independent of finite HP.
    final fillContent = MiningContentRegistry.stellarMining(
      maxMineHp: const {},
    );

    MiningSave save({
      Set<MiningPlanetId> unlockedPlanets = const {MiningPlanetId.homeworld},
      Map<MiningSiteId, SiteProgress> sites = const {},
    }) => stateWith(
      sites: sites,
    ).copyWith(lastAccruedAtUtc: anchor, unlockedPlanetIds: unlockedPlanets);

    SiteProgress producing(double storedAmount) => progress(
      stage: MiningSiteStage.built,
      commissioned: true,
      storedAmount: storedAmount,
      rigs: t1,
    );

    test('returns null when no site is producing toward non-full storage', () {
      // Fresh state: landingBasin is available, every other site locked.
      expect(nextStorageFull(fillContent, save()), isNull);
      expect(
        nextStorageFull(
          fillContent,
          save(sites: {MiningSiteId.landingBasin: producing(900)}),
        ),
        isNull,
      );
    });

    test('projects a single producing site to its anchored fill instant', () {
      final result = nextStorageFull(
        fillContent,
        save(sites: {MiningSiteId.landingBasin: producing(45)}),
      );

      expect(result!.site, MiningSiteId.landingBasin);
      // (900 - 45) / 0.125 = 6840 s after the anchor.
      expect(result.atUtc, anchor.add(const Duration(seconds: 6840)));
    });

    test('picks the earliest fill across two unlocked planets', () {
      final result = nextStorageFull(
        fillContent,
        save(
          unlockedPlanets: const {
            MiningPlanetId.homeworld,
            MiningPlanetId.lunarFrontier,
          },
          sites: {
            MiningSiteId.landingBasin: producing(45), // fills in 6840 s
            MiningSiteId.frozenBasin: producing(1750), // fills in 200 s
          },
        ),
      );

      expect(result!.site, MiningSiteId.frozenBasin);
      expect(result.atUtc, anchor.add(const Duration(seconds: 200)));
    });

    test(
      'skips locked planets and locked, available, idle, and full sites',
      () {
        // frozenBasin would fill first, but its planet is locked.
        expect(
          nextStorageFull(
            fillContent,
            save(
              sites: {
                MiningSiteId.landingBasin: producing(45),
                MiningSiteId.frozenBasin: producing(7150),
              },
            ),
          )!.site,
          MiningSiteId.landingBasin,
        );

        // None of these carbonRidge shapes projects a fill instant: the
        // first is locked, the next two are already over their weighted
        // capacity, and the last is exactly full, so landingBasin's 6840 s
        // is the only projection and wins every time.
        final excludedCarbonRidge = [
          progress(
            stage: MiningSiteStage.prospect,
            commissioned: true,
            storedAmount: 3000,
            rigs: t1,
          ), // locked site
          progress(
            stage: MiningSiteStage.built,
            commissioned: false,
            storedAmount: 3000,
            rigs: t1,
          ), // not commissioned
          progress(
            stage: MiningSiteStage.built,
            commissioned: true,
            storedAmount: 3000,
          ), // idle: no rigs
          progress(
            stage: MiningSiteStage.built,
            commissioned: true,
            storedAmount: 1350,
            rigs: t1,
          ), // already full
        ];
        for (final carbonRidge in excludedCarbonRidge) {
          final result = nextStorageFull(
            fillContent,
            save(
              sites: {
                MiningSiteId.landingBasin: producing(45),
                MiningSiteId.carbonRidge: carbonRidge,
              },
            ),
          );
          expect(result!.site, MiningSiteId.landingBasin);
        }
      },
    );

    test('keeps the authored-first site on a fill-time tie', () {
      final result = nextStorageFull(
        fillContent,
        save(
          sites: {
            MiningSiteId.landingBasin: producing(600), // 300 / 0.125 = 2400 s
            MiningSiteId.carbonRidge: producing(900), // 450 / 0.1875 = 2400 s
          },
        ),
      );

      expect(result!.site, MiningSiteId.landingBasin);
      expect(result.atUtc, anchor.add(const Duration(seconds: 2400)));
    });
  });

  group('activePlanetTotals', () {
    test('matches the deck totals without building cards', () {
      final state = stateWith(
        sites: {
          MiningSiteId.landingBasin: progress(
            stage: MiningSiteStage.built,
            commissioned: true,
            storedAmount: 10,
            rigs: [MiningRigPlacement(tier: RigTier.t1, cell: landingCell)],
          ),
          MiningSiteId.carbonRidge: progress(
            stage: MiningSiteStage.built,
            commissioned: true,
            storedAmount: 5,
          ),
        },
      );

      final totals = activePlanetTotals(content, state);
      final deck = SiteDeckView.from(
        state: state,
        content: content,
        isBusy: false,
      );

      expect(totals.cargo, deck.totalCargo);
      expect(totals.capacity, deck.totalCapacity);
      expect(totals.projectedValue, deck.projectedValue);
      expect(totals.capacity, 900);
      expect(totals.projectedValue, 55);
    });
  });

  group('MiningSaleAffordance', () {
    MiningSalePlan planFor({
      double gold = 0,
      double coal = 0,
      int goldStock = 0,
      int coalStock = 0,
      Map<ResourceType, int?> keep = const {},
    }) => MiningSalePlan.of(
      content,
      stateWith(
        sites: {
          MiningSiteId.landingBasin: progress(
            stage: MiningSiteStage.built,
            commissioned: true,
            storedAmount: gold,
          ),
          MiningSiteId.carbonRidge: progress(
            stage: MiningSiteStage.built,
            commissioned: true,
            storedAmount: coal,
          ),
        },
        stock: {ResourceType.gold: goldStock, ResourceType.coal: coalStock},
        keep: keep,
      ),
    );

    test('disables sale with busy copy while an action is in flight', () {
      final sale = MiningSaleAffordance.from(
        isBusy: true,
        plan: planFor(gold: 10),
      );

      expect(sale.canSell, isFalse);
      expect(sale.projectedValue, 40);
      expect(sale.label, 'Finishing previous action…');
    });

    test('enables sale with the projected cash copy', () {
      final sale = MiningSaleAffordance.from(
        isBusy: false,
        plan: planFor(gold: 10),
      );

      expect(sale.canSell, isTrue);
      expect(sale.projectedValue, 40);
      expect(sale.label, 'Sell all cargo for 40 cash.');
    });

    test('sells cargo whose projected value floors to zero cash', () {
      final sale = MiningSaleAffordance.from(
        isBusy: false,
        plan: planFor(gold: 0.1),
      );

      expect(sale.canSell, isTrue);
      expect(sale.projectedValue, 0);
      expect(sale.label, 'Sell all cargo for 0 cash.');
    });

    test('disables sale with empty copy when there is no cargo', () {
      final sale = MiningSaleAffordance.from(isBusy: false, plan: planFor());

      expect(sale.canSell, isFalse);
      expect(sale.projectedValue, 0);
      expect(sale.label, 'No cargo to sell.');
    });

    test('enables a stock-only sale with zero cargo', () {
      final plan = planFor(goldStock: 10);
      final sale = MiningSaleAffordance.from(isBusy: false, plan: plan);

      expect(plan.isEmpty, isFalse);
      expect(sale.canSell, isTrue);
      expect(sale.projectedValue, 40);
      expect(sale.kept, isEmpty);
      expect(sale.soldFromStock, {ResourceType.gold: 10});
      expect(sale.label, 'Sell for 40 cash, 10 Gold from stock.');
    });

    test('labels an ordinary sale with the unchanged copy', () {
      final sale = MiningSaleAffordance.from(
        isBusy: false,
        plan: planFor(gold: 10),
      );

      expect(sale.label, 'Sell all cargo for 40 cash.');
    });

    test('labels a stock-only sale with the sold resources', () {
      final sale = MiningSaleAffordance.from(
        isBusy: false,
        plan: planFor(goldStock: 300),
      );

      expect(sale.label, 'Sell for 1,200 cash, 300 Gold from stock.');
    });

    test('labels a keep-only sale with the kept resources', () {
      final sale = MiningSaleAffordance.from(
        isBusy: false,
        plan: planFor(coal: 22, keep: {ResourceType.coal: 12}),
      );

      expect(sale.projectedValue, 30);
      expect(sale.kept, {ResourceType.coal: 12});
      expect(sale.label, 'Sell for 30 cash, keep 12 Coal.');
    });

    test('formats whole stock units without a double round-trip', () {
      final units = int.parse('9007199259999999');
      final sale = MiningSaleAffordance.from(
        isBusy: false,
        plan: planFor(goldStock: units),
      );

      expect(sale.soldFromStock, {ResourceType.gold: units});
      expect(sale.label, contains('9,007,199.25B Gold from stock'));
    }, skip: kIsWeb);

    test('labels a mixed sale with stock before kept resources', () {
      final sale = MiningSaleAffordance.from(
        isBusy: false,
        plan: planFor(
          gold: 12,
          coalStock: 300,
          keep: {ResourceType.gold: 12, ResourceType.coal: 0},
        ),
      );

      expect(sale.projectedValue, 900);
      expect(sale.soldFromStock, {ResourceType.coal: 300});
      expect(sale.kept, {ResourceType.gold: 12});
      expect(
        sale.label,
        'Sell for 900 cash, 300 Coal from stock, keep 12 Gold.',
      );
    });
  });

  group('SiteDeckView.sale', () {
    test('projects a sellable aggregate across active-planet cargo', () {
      final view = SiteDeckView.from(
        state: stateWith(
          sites: {
            MiningSiteId.landingBasin: progress(
              stage: MiningSiteStage.built,
              commissioned: true,
              storedAmount: 10,
            ),
            MiningSiteId.carbonRidge: progress(
              stage: MiningSiteStage.built,
              commissioned: true,
              storedAmount: 5,
            ),
          },
        ),
        content: content,
        isBusy: false,
      );

      expect(view.totalCargo, 15);
      // 10 Gold at 4 cash/unit + 5 Coal at 3 cash/unit.
      expect(view.projectedValue, 55);
      expect(view.sale.canSell, isTrue);
      expect(view.sale.projectedValue, 55);
      expect(view.sale.label, 'Sell all cargo for 55 cash.');
    });

    test('sells a tiny-sale aggregate that floors to zero cash', () {
      // 0.1 Gold (0.4 gross) + 0.1 Coal (0.3 gross) floor to 0 together.
      final view = SiteDeckView.from(
        state: stateWith(
          sites: {
            MiningSiteId.landingBasin: progress(
              stage: MiningSiteStage.built,
              commissioned: true,
              storedAmount: 0.1,
            ),
            MiningSiteId.carbonRidge: progress(
              stage: MiningSiteStage.built,
              commissioned: true,
              storedAmount: 0.1,
            ),
          },
        ),
        content: content,
        isBusy: false,
      );

      expect(view.projectedValue, 0);
      expect(view.sale.canSell, isTrue);
      expect(view.sale.projectedValue, 0);
      expect(view.sale.label, 'Sell all cargo for 0 cash.');
    });

    test('disables the sale while the shell is busy', () {
      final view = SiteDeckView.from(
        state: stateWith(
          sites: {
            MiningSiteId.landingBasin: progress(
              stage: MiningSiteStage.built,
              commissioned: true,
              storedAmount: 10,
            ),
          },
        ),
        content: content,
        isBusy: true,
      );

      expect(view.sale.canSell, isFalse);
      expect(view.sale.label, 'Finishing previous action…');
    });

    test('values cargo across every unlocked planet, not just the active', () {
      final view = SiteDeckView.from(
        state: stateWith(
          unlockedPlanetIds: const {
            MiningPlanetId.homeworld,
            MiningPlanetId.lunarFrontier,
          },
          sites: {
            MiningSiteId.landingBasin: progress(
              stage: MiningSiteStage.built,
              commissioned: true,
              storedAmount: 10,
            ),
            MiningSiteId.frozenBasin: progress(
              stage: MiningSiteStage.built,
              commissioned: true,
              storedAmount: 20,
            ),
          },
        ),
        content: content,
        isBusy: false,
      );

      expect(view.projectedValue, 40);
      expect(view.totalCargo, 10);
      expect(view.sale.canSell, isTrue);
      expect(view.sale.projectedValue, 160);
      expect(view.sale.label, 'Sell all cargo for 160 cash.');
    });

    test(
      'enables the sale when only an inactive unlocked planet has cargo',
      () {
        final view = SiteDeckView.from(
          state: stateWith(
            unlockedPlanetIds: const {
              MiningPlanetId.homeworld,
              MiningPlanetId.lunarFrontier,
            },
            sites: {
              MiningSiteId.frozenBasin: progress(
                stage: MiningSiteStage.built,
                commissioned: true,
                storedAmount: 20,
              ),
            },
          ),
          content: content,
          isBusy: false,
        );

        expect(view.projectedValue, 0);
        expect(view.totalCargo, 0);
        expect(view.sale.canSell, isTrue);
        expect(view.sale.projectedValue, 120);
        expect(view.sale.label, 'Sell all cargo for 120 cash.');
      },
    );

    test('projects the keep-adjusted plan value and label', () {
      final state = stateWith(
        sites: {
          MiningSiteId.landingBasin: progress(
            stage: MiningSiteStage.built,
            commissioned: true,
            storedAmount: 10,
          ),
        },
        keep: {ResourceType.gold: 6},
      );
      final plan = MiningSalePlan.of(content, state);
      final view = SiteDeckView.from(
        state: state,
        content: content,
        isBusy: false,
      );

      expect(plan.revenue, 16);
      expect(view.sale.canSell, isTrue);
      expect(view.sale.projectedValue, plan.revenue);
      expect(view.sale.kept, plan.kept);
      expect(view.sale.label, 'Sell for 16 cash, keep 6 Gold.');
    });
  });

  group('maximum UTC boundary', () {
    final maxUtc = DateTime.fromMicrosecondsSinceEpoch(
      8640000000000000000,
      isUtc: true,
    );

    test('projects a deck fill and alert that land before the maximum', () {
      final anchor = maxUtc.subtract(const Duration(hours: 4));
      final pocketContent = MiningContentRegistry.stellarMining(
        maxMineHp: const {},
      );
      final base = MiningSave.initial(nowUtc: anchor);
      final state = base.copyWith(
        sites: {
          ...base.sites,
          MiningSiteId.landingBasin: progress(
            stage: MiningSiteStage.built,
            commissioned: true,
            rigs: [MiningRigPlacement(tier: RigTier.t1, cell: landingCell)],
          ),
        },
      );

      final view = SiteDeckView.from(
        state: state,
        content: pocketContent,
        isBusy: false,
      );

      expect(
        view.cards[MiningSiteId.landingBasin]!.timeToFull,
        const Duration(hours: 2),
      );
      final next = nextStorageFull(pocketContent, state);
      expect(next, isNotNull);
      expect(next!.site, MiningSiteId.landingBasin);
      expect(next.atUtc, anchor.add(const Duration(hours: 2)));
      expect(next.atUtc.isBefore(maxUtc), isTrue);
    });
  });

  group('weighted placement metrics and depth', () {
    const history = MineProgress(everExhausted: true);
    final seamCell =
        landingSite.perimeterCellsByDeposit[landingSite.deposits[6]]!.first;
    final pocketRig = MiningRigPlacement(tier: RigTier.t1, cell: landingCell);
    final seamRig = MiningRigPlacement(tier: RigTier.t1, cell: seamCell);
    final anchor = DateTime.utc(2026, 8, 26, 12);

    MiningSave saveFor(SiteProgress site) => stateWith(
      sites: {MiningSiteId.landingBasin: site},
    ).copyWith(lastAccruedAtUtc: anchor);

    SiteMetrics metricsFor(
      SiteProgress site, {
      MiningContentRegistry? registry,
    }) => SiteMetrics.of(
      content: registry ?? content,
      site: (registry ?? content).site(MiningSiteId.landingBasin),
      progress: site,
      technology: const TechnologyLevels(),
    );

    test('capacity uses every placement and rate only working ones', () {
      final mixed = progress(
        stage: MiningSiteStage.built,
        rigs: [pocketRig, seamRig],
        mines: [history, history, ...MineProgress.pristineList.skip(2)],
      );
      final metrics = metricsFor(mixed);

      expect(metrics.capacity, 2700);
      expect(metrics.rate, 0.375);

      final drySeamMines = <MineProgress>[
        history,
        history,
        ...MineProgress.pristineList.skip(2),
      ];
      drySeamMines[6] = MineProgress(
        remainingHp: 0,
        refillAtUtc: anchor.add(const Duration(hours: 1)),
        everExhausted: true,
      );
      final drySeam = progress(
        stage: MiningSiteStage.built,
        rigs: [pocketRig, seamRig],
        mines: drySeamMines,
      );
      final dryMetrics = metricsFor(drySeam);

      expect(dryMetrics.capacity, 2700);
      expect(dryMetrics.rate, 0.125);
      expect(dryMetrics.dryMineCount, 1);
      expect(dryMetrics.idleRigCount, 1);
    });

    test('exposes the layout depth and counts on the card', () {
      final view = SiteDeckView.from(
        state: saveFor(
          progress(
            stage: MiningSiteStage.built,
            rigs: [pocketRig],
            mines: [history, history, ...MineProgress.pristineList.skip(2)],
          ),
        ),
        content: content,
        isBusy: false,
      );
      final card = view.cards[MiningSiteId.landingBasin]!;

      expect(card.openBands, 2);
      expect(card.exhaustedCounts[MiningBand.pockets], 2);
      expect(card.exhaustedCounts[MiningBand.seams], 0);
      expect(card.exhaustedCounts[MiningBand.lodes], 0);
      expect(card.exhaustedCounts[MiningBand.motherlode], 0);
    });

    test('staffed uncommissioned and all-dry sites stay operational', () {
      final view = SiteDeckView.from(
        state: stateWith(
          sites: {
            MiningSiteId.landingBasin: progress(
              stage: MiningSiteStage.built,
              rigs: [pocketRig],
            ),
            MiningSiteId.carbonRidge: progress(
              stage: MiningSiteStage.built,
              commissioned: true,
            ),
            MiningSiteId.graniteCrater: progress(
              stage: MiningSiteStage.built,
              rigs: [MiningRigPlacement(tier: RigTier.t1, cell: graniteCell)],
              mines: [
                MineProgress(
                  remainingHp: 0,
                  refillAtUtc: anchor.add(const Duration(hours: 1)),
                  everExhausted: true,
                ),
                ...MineProgress.pristineList.skip(1),
              ],
            ),
          },
        ),
        content: content,
        isBusy: false,
      );

      expect(
        view.cards[MiningSiteId.landingBasin]!.state,
        MiningSiteCardState.operational,
      );
      expect(
        view.cards[MiningSiteId.carbonRidge]!.state,
        MiningSiteCardState.idle,
      );
      expect(
        view.cards[MiningSiteId.graniteCrater]!.state,
        MiningSiteCardState.operational,
      );
      expect(view.commissionedCount, 1);
    });

    test('an uncommissioned working site still projects its full cargo', () {
      final pocketContent = MiningContentRegistry.stellarMining(
        maxMineHp: const {},
      );
      final state = saveFor(
        progress(
          stage: MiningSiteStage.built,
          storedAmount: 45,
          rigs: [pocketRig],
        ),
      );

      final view = SiteDeckView.from(
        state: state,
        content: pocketContent,
        isBusy: false,
      );
      final card = view.cards[MiningSiteId.landingBasin]!;

      expect(card.state, MiningSiteCardState.operational);
      expect(card.capacity, 900);
      expect(card.rate, 0.125);
      expect(card.timeToFull, const Duration(seconds: 6840));
      expect(
        nextStorageFull(pocketContent, state)?.atUtc,
        anchor.add(const Duration(seconds: 6840)),
      );
      expect(activePlanetTotals(pocketContent, state).capacity, 900);
    });
  });
}
