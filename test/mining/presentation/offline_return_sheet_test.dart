import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart' show ByteData, FontLoader;
import 'package:flutter_test/flutter_test.dart';
import 'package:horologium/game/resources/resource_type.dart';
import 'package:horologium/mining/mining_content.dart';
import 'package:horologium/mining/mining_grid.dart';
import 'package:horologium/mining/mining_simulation.dart';
import 'package:horologium/mining/mining_state.dart';
import 'package:horologium/mining/presentation/offline_return_sheet.dart';
import 'package:horologium/mining/presentation/mining_visuals.dart';
import 'package:horologium/mining/mining_stockpile.dart';
import 'package:horologium/mining/site_deck_view.dart';

import '../../support/mining_grid_fixtures.dart';

final _now = DateTime.utc(2026, 8, 26, 12);

SiteProgress _site({double stored = 0}) => SiteProgress(
  stage: MiningSiteStage.built,
  commissioned: true,
  storedAmount: stored,
  rigPlacements: const [],
);

MiningSave _state({
  int relaunchCount = 0,
  Set<MiningPlanetId>? unlockedPlanets,
  Map<MiningSiteId, SiteProgress>? sites,
  Map<ResourceType, int>? stock,
  Map<ResourceType, int?>? keep,
}) {
  final base = MiningSave.initial(nowUtc: _now, relaunchCount: relaunchCount);
  return base.copyWith(
    unlockedPlanetIds: unlockedPlanets,
    sites: sites == null ? null : {...base.sites, ...sites},
    stock: stock == null ? null : {...base.stock, ...stock},
    keep: keep == null ? null : {...base.keep, ...keep},
  );
}

/// Production typography: the inherited text styles only use Orbitron when
/// the theme selects it, so loading the font alone is not enough.
MaterialApp _app(Widget home) => MaterialApp(
  theme: ThemeData(brightness: Brightness.dark, fontFamily: 'Orbitron'),
  home: home,
);

/// Pumps the five-planet return sheet and proves no report can paint in the
/// pinned cash chip's band or under the pinned footer.
Future<void> _expectPortraitReportViewport(
  WidgetTester tester,
  Size size, {
  double padTop = 0,
}) async {
  await tester.pumpWidget(
    _app(
      Scaffold(
        body: OfflineReturnSheet(
          summary: _fivePlanetSummary,
          content: MiningContentRegistry.stellarMining(),
          state: _state(),
          onSellCargo: () {},
        ),
      ),
    ),
  );
  await tester.pump();

  // The reduced inner padding keeps the opening composition at its old spot.
  final headingPill = tester.getRect(
    find
        .ancestor(
          of: find.text('FLEET RETURNED'),
          matching: find.byType(Container),
        )
        .first,
  );
  expect(
    headingPill.top,
    moreOrLessEquals(
      (size.height * .286).clamp(140.0, 250.0) + padTop,
      epsilon: .01,
    ),
  );

  final chip = tester.getRect(find.byKey(const Key('mining-cash-chip')));
  final scroll = find.byKey(const Key('offline-return-scroll'));
  final footer = find.byKey(const Key('offline-return-footer'));
  final viewport = tester.getRect(scroll);
  final openingFooter = tester.getRect(footer);
  expect(viewport.top, greaterThanOrEqualTo(chip.bottom));
  expect(viewport.overlaps(openingFooter), isFalse);
  expect(openingFooter.bottom, size.height);

  // Scroll the report list until its first card reaches the viewport top.
  final homeworld = find.byKey(const Key('offline-return-planet-homeworld'));
  for (var i = 0; i < 20 && tester.getRect(homeworld).top > viewport.top; i++) {
    await tester.drag(scroll, const Offset(0, -80));
    await tester.pump();
  }
  expect(tester.getRect(homeworld).top, lessThanOrEqualTo(viewport.top));

  // Every one of the five reports stays inside the viewport and above the
  // still-pinned footer; the footer is re-measured after each scroll.
  for (final planet in MiningPlanetId.values) {
    final report = find.byKey(Key('offline-return-planet-${planet.name}'));
    await tester.ensureVisible(report);
    await tester.pump();
    final rect = tester.getRect(report);
    final pinnedFooter = tester.getRect(footer);
    // ensureVisible top-aligns the card; the sub-pixel offset is rounding.
    expect(rect.top, greaterThanOrEqualTo(viewport.top - 0.01));
    expect(rect.bottom, lessThanOrEqualTo(pinnedFooter.top));
    expect(rect.overlaps(chip), isFalse);
    expect(pinnedFooter.bottom, size.height);
    expect(pinnedFooter.top, greaterThanOrEqualTo(0));
  }
  expect(
    find.byKey(const Key('offline-return-sell-all')).hitTestable(),
    findsOneWidget,
  );
  expect(
    find.byKey(const Key('offline-return-next-action')).hitTestable(),
    findsOneWidget,
  );
  expect(tester.takeException(), isNull);
}

void main() {
  // Real Orbitron metrics: the test font's square glyphs understate line
  // height, hiding footer overlap on the small viewports.
  setUpAll(() async {
    if (kIsWeb) return;
    final loader = FontLoader('Orbitron')
      ..addFont(
        File(
          'assets/fonts/Orbitron-Variable.ttf',
        ).readAsBytes().then(ByteData.sublistView),
      );
    await loader.load();
  });

  testWidgets('the viewport harness inherits production Orbitron typography', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 640);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      _app(
        Scaffold(
          body: OfflineReturnSheet(
            summary: _fivePlanetSummary,
            content: MiningContentRegistry.stellarMining(),
            state: _state(),
            onSellCargo: () {},
          ),
        ),
      ),
    );
    await tester.pump();

    final heading = tester.widget<RichText>(
      find.descendant(
        of: find.textContaining('Credited'),
        matching: find.byType(RichText),
      ),
    );
    expect((heading.text as TextSpan).style?.fontFamily, 'Orbitron');
  });

  testWidgets('landscape continue action is visible without scrolling', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(874, 402);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    await tester.pumpWidget(
      _app(
        Scaffold(
          body: Align(
            alignment: Alignment.bottomRight,
            child: Padding(
              padding: EdgeInsets.zero,
              child: OfflineReturnSheet(
                content: MiningContentRegistry.stellarMining(),
                state: _state(),
                onSellCargo: () {},
                summary: const OfflineProductionSummary(
                  elapsedAway: Duration(hours: 30),
                  elapsedUsed: Duration(hours: 24),
                  produced: {ResourceType.gold: 742.5},
                  productionByPlanet: {
                    MiningPlanetId.homeworld: {
                      ResourceType.gold: 742.5,
                      ResourceType.coal: 318,
                      ResourceType.stone: 96.4,
                    },
                  },
                  fullSites: {MiningSiteId.landingBasin},
                  wasOfflineCapped: true,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    final button = find.byKey(const Key('offline-return-sell-all'));
    expect(button.hitTestable(), findsOneWidget);
    final report = find.byKey(const Key('offline-return-planet-homeworld'));
    expect(tester.widget<Container>(report).decoration, isNull);
    expect(tester.getRect(report).top, 52);
    expect(tester.getRect(report).left, 421);
    expect(tester.getRect(button).bottom, lessThanOrEqualTo(402));
    expect(find.text('Credited\n24h 00m'), findsOneWidget);
    expect(find.text('Capped at 24h 00m per window.'), findsOneWidget);
    expect(find.textContaining('Logistics'), findsNothing);
    expect(
      tester.getRect(find.byKey(const Key('offline-return-cap'))).bottom,
      lessThanOrEqualTo(402),
    );
    expect(
      tester.getRect(find.text('Storage full: Landing Basin.')).bottom,
      lessThanOrEqualTo(402),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('renders one section per producing planet with catalog-resolved '
      'full sites', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 640);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    const summary = OfflineProductionSummary(
      elapsedAway: Duration(hours: 2),
      elapsedUsed: Duration(hours: 2),
      produced: {
        ResourceType.gold: 5.0,
        ResourceType.waterIce: 20.0,
        ResourceType.ironOre: 8.0,
      },
      productionByPlanet: {
        MiningPlanetId.homeworld: {ResourceType.gold: 5.0},
        MiningPlanetId.lunarFrontier: {ResourceType.waterIce: 20.0},
        MiningPlanetId.marsFrontier: {ResourceType.ironOre: 8.0},
      },
      fullSites: {
        MiningSiteId.graniteCrater,
        MiningSiteId.heliumMare,
        MiningSiteId.cobaltChasm,
      },
      wasOfflineCapped: false,
    );

    await tester.pumpWidget(
      _app(
        Scaffold(
          body: OfflineReturnSheet(
            summary: summary,
            content: MiningContentRegistry.stellarMining(),
            state: _state(),
            onSellCargo: () {},
          ),
        ),
      ),
    );
    await tester.pump();

    expect(
      tester.widget<Image>(find.byKey(const Key('offline-return-hero'))).image,
      isA<AssetImage>(),
    );

    final homeworld = find.byKey(const Key('offline-return-planet-homeworld'));
    final lunar = find.byKey(const Key('offline-return-planet-lunarFrontier'));
    final mars = find.byKey(const Key('offline-return-planet-marsFrontier'));
    expect(homeworld, findsOneWidget);
    expect(lunar, findsOneWidget);
    expect(mars, findsOneWidget);

    // Each planet's production rows and silhouettes live under its section.
    expect(
      find.descendant(of: homeworld, matching: find.text('Gold')),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: homeworld,
        matching: find.byKey(const Key('offline-resource-gold')),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(of: homeworld, matching: find.text('+5.0')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: lunar, matching: find.text('Water Ice')),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: lunar,
        matching: find.byIcon(
          MiningContentRegistry
              .resourceSilhouettes[ResourceType.waterIce]!
              .icon,
        ),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(of: lunar, matching: find.text('+20.0')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: mars, matching: find.text('Iron Ore')),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: mars,
        matching: find.byIcon(
          MiningContentRegistry.resourceSilhouettes[ResourceType.ironOre]!.icon,
        ),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(of: mars, matching: find.text('+8.0')),
      findsOneWidget,
    );

    // fullSites is flat; each site name resolves to its own planet section
    // via the catalog.
    expect(
      find.descendant(
        of: homeworld,
        matching: find.text('Storage full: Granite Crater.'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: lunar,
        matching: find.text('Storage full: Helium Mare.'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: mars,
        matching: find.text('Storage full: Cobalt Chasm.'),
      ),
      findsOneWidget,
    );

    expect(tester.takeException(), isNull);
  });

  for (final size in const [Size(360, 640), Size(430, 932)]) {
    testWidgets('lists a Ceres section with its silhouettes at '
        '${size.width.toInt()}x${size.height.toInt()}', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      const summary = OfflineProductionSummary(
        elapsedAway: Duration(hours: 2),
        elapsedUsed: Duration(hours: 2),
        produced: {
          ResourceType.nickelOre: 4320.0,
          ResourceType.platinum: 3240.0,
          ResourceType.iridium: 12.5,
        },
        productionByPlanet: {
          MiningPlanetId.ceresFrontier: {
            ResourceType.nickelOre: 4320.0,
            ResourceType.platinum: 3240.0,
            ResourceType.iridium: 12.5,
          },
        },
        fullSites: {MiningSiteId.nickelShoals},
        wasOfflineCapped: false,
      );

      await tester.pumpWidget(
        _app(
          Scaffold(
            body: OfflineReturnSheet(
              summary: summary,
              content: MiningContentRegistry.stellarMining(),
              state: _state(),
              onSellCargo: () {},
            ),
          ),
        ),
      );
      await tester.pump();

      final ceres = find.byKey(
        const Key('offline-return-planet-ceresFrontier'),
      );
      expect(ceres, findsOneWidget);
      for (final (resource, name, amount) in const [
        (ResourceType.nickelOre, 'Nickel Ore', '+4,320'),
        (ResourceType.platinum, 'Platinum', '+3,240'),
        (ResourceType.iridium, 'Iridium', '+12.5'),
      ]) {
        expect(
          find.descendant(of: ceres, matching: find.text(name)),
          findsOneWidget,
        );
        expect(
          find.descendant(of: ceres, matching: find.text(amount)),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: ceres,
            matching: find.byKey(Key('offline-resource-${resource.name}')),
          ),
          findsOneWidget,
        );
      }
      expect(
        find.descendant(
          of: ceres,
          matching: find.textContaining('Nickel Shoals'),
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });
  }

  for (final size in const [Size(360, 640), Size(430, 932)]) {
    testWidgets('lists an Io section with its silhouettes at '
        '${size.width.toInt()}x${size.height.toInt()}', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      const summary = OfflineProductionSummary(
        elapsedAway: Duration(hours: 2),
        elapsedUsed: Duration(hours: 2),
        produced: {
          ResourceType.sulfur: 4320.0,
          ResourceType.cinnabar: 3240.0,
          ResourceType.osmium: 12.5,
        },
        productionByPlanet: {
          MiningPlanetId.ioFrontier: {
            ResourceType.sulfur: 4320.0,
            ResourceType.cinnabar: 3240.0,
            ResourceType.osmium: 12.5,
          },
        },
        fullSites: {MiningSiteId.sulfurFlats},
        wasOfflineCapped: false,
      );

      await tester.pumpWidget(
        _app(
          Scaffold(
            body: OfflineReturnSheet(
              summary: summary,
              content: MiningContentRegistry.stellarMining(),
              state: _state(),
              onSellCargo: () {},
            ),
          ),
        ),
      );
      await tester.pump();

      final io = find.byKey(const Key('offline-return-planet-ioFrontier'));
      expect(io, findsOneWidget);
      for (final (resource, name, amount) in const [
        (ResourceType.sulfur, 'Sulfur', '+4,320'),
        (ResourceType.cinnabar, 'Cinnabar', '+3,240'),
        (ResourceType.osmium, 'Osmium', '+12.5'),
      ]) {
        expect(
          find.descendant(of: io, matching: find.text(name)),
          findsOneWidget,
        );
        expect(
          find.descendant(of: io, matching: find.text(amount)),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: io,
            matching: find.byIcon(
              MiningContentRegistry.resourceSilhouettes[resource]!.icon,
            ),
          ),
          findsOneWidget,
        );
      }
      expect(
        find.descendant(of: io, matching: find.textContaining('Sulfur Flats')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('shows credited time and the per-window cap', (tester) async {
    final content = MiningContentRegistry.stellarMining();
    const summary = OfflineProductionSummary(
      elapsedAway: Duration(hours: 30),
      elapsedUsed: Duration(hours: 24),
      produced: {ResourceType.gold: 1.0},
      productionByPlanet: {
        MiningPlanetId.homeworld: {ResourceType.gold: 1.0},
      },
      fullSites: {},
      wasOfflineCapped: true,
    );

    await tester.pumpWidget(
      _app(
        Scaffold(
          body: OfflineReturnSheet(
            summary: summary,
            content: content,
            state: _state(),
            onSellCargo: () {},
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('Credited\n24h 00m'), findsOneWidget);
    expect(find.text('Capped at 24h 00m per window.'), findsOneWidget);
  });

  testWidgets('renders large hauls as whole separated units', (tester) async {
    const summary = OfflineProductionSummary(
      elapsedAway: Duration(hours: 2),
      elapsedUsed: Duration(hours: 2),
      produced: {ResourceType.gold: 12960.4},
      productionByPlanet: {
        MiningPlanetId.homeworld: {ResourceType.gold: 12960.4},
      },
      fullSites: {},
      wasOfflineCapped: false,
    );
    await tester.pumpWidget(
      _app(
        Scaffold(
          body: OfflineReturnSheet(
            summary: summary,
            content: MiningContentRegistry.stellarMining(),
            state: _state(),
            onSellCargo: () {},
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('+12,960'), findsOneWidget);
    expect(find.text('Credited\n2h 00m'), findsOneWidget);
  });

  testWidgets('keeps the continue action reachable at phone text scale', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(430, 932);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    const summary = OfflineProductionSummary(
      elapsedAway: Duration(minutes: 30),
      elapsedUsed: Duration(minutes: 30),
      produced: {ResourceType.gold: 1},
      productionByPlanet: {
        MiningPlanetId.homeworld: {ResourceType.gold: 1},
      },
      fullSites: {},
      wasOfflineCapped: false,
    );
    await tester.pumpWidget(
      _app(
        MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(1.3)),
          child: Scaffold(
            body: OfflineReturnSheet(
              summary: summary,
              content: MiningContentRegistry.stellarMining(),
              state: _state(),
              onSellCargo: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    final sellAll = find.byKey(const Key('offline-return-sell-all'));
    expect(tester.getSize(sellAll).height, greaterThanOrEqualTo(48));
    expect(MiningVisuals.offlineHero, isNotEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'reports each planet post-accrual sellable value with the run multiplier',
    (tester) async {
      final content = MiningContentRegistry.stellarMining();
      const summary = OfflineProductionSummary(
        elapsedAway: Duration(hours: 1),
        elapsedUsed: Duration(hours: 1),
        produced: {ResourceType.gold: 5, ResourceType.waterIce: 20},
        productionByPlanet: {
          MiningPlanetId.homeworld: {ResourceType.gold: 5},
          MiningPlanetId.lunarFrontier: {ResourceType.waterIce: 20},
        },
        fullSites: {},
        wasOfflineCapped: false,
      );
      MiningSave sellable({int relaunchCount = 0}) => _state(
        relaunchCount: relaunchCount,
        unlockedPlanets: {
          MiningPlanetId.homeworld,
          MiningPlanetId.lunarFrontier,
        },
        sites: {
          MiningSiteId.landingBasin: _site(stored: 105),
          MiningSiteId.frozenBasin: _site(stored: 20),
        },
      );

      Future<void> pumpSheet(MiningSave state) => tester.pumpWidget(
        _app(
          Scaffold(
            body: OfflineReturnSheet(
              summary: summary,
              content: content,
              state: state,
              onSellCargo: () {},
            ),
          ),
        ),
      );

      String? saleLabel(MiningPlanetId id) => tester
          .widget<Text>(find.byKey(Key('offline-return-sale-${id.name}')))
          .data;

      await pumpSheet(sellable());
      await tester.pump();
      expect(saleLabel(MiningPlanetId.homeworld), '420');
      expect(saleLabel(MiningPlanetId.lunarFrontier), '120');

      await pumpSheet(sellable(relaunchCount: 1));
      await tester.pump();
      expect(saleLabel(MiningPlanetId.homeworld), '630');
      expect(saleLabel(MiningPlanetId.lunarFrontier), '180');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('collapses the warnings only when every authored site is full', (
    tester,
  ) async {
    final content = MiningContentRegistry.stellarMining();
    const summary = OfflineProductionSummary(
      elapsedAway: Duration(hours: 1),
      elapsedUsed: Duration(hours: 1),
      produced: {ResourceType.gold: 5, ResourceType.waterIce: 20},
      productionByPlanet: {
        MiningPlanetId.homeworld: {ResourceType.gold: 5},
        MiningPlanetId.lunarFrontier: {ResourceType.waterIce: 20},
      },
      fullSites: {
        MiningSiteId.landingBasin,
        MiningSiteId.carbonRidge,
        MiningSiteId.graniteCrater,
        MiningSiteId.heliumMare,
      },
      wasOfflineCapped: false,
    );

    await tester.pumpWidget(
      _app(
        Scaffold(
          body: OfflineReturnSheet(
            summary: summary,
            content: content,
            state: _state(),
            onSellCargo: () {},
          ),
        ),
      ),
    );
    await tester.pump();

    final homeworld = find.byKey(const Key('offline-return-planet-homeworld'));
    final lunar = find.byKey(const Key('offline-return-planet-lunarFrontier'));
    expect(
      find.descendant(
        of: homeworld,
        matching: find.text('All 3 sites full · sell to resume'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: homeworld,
        matching: find.textContaining('Storage full:'),
      ),
      findsNothing,
    );
    expect(
      find.descendant(
        of: lunar,
        matching: find.text('Storage full: Helium Mare.'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(of: lunar, matching: find.textContaining('sites full')),
      findsNothing,
    );

    // Selling clears cargo on every unlocked planet, so the all-full prompt
    // reads the same whether or not the planet is active.
    const nonActiveAllFullSummary = OfflineProductionSummary(
      elapsedAway: Duration(hours: 1),
      elapsedUsed: Duration(hours: 1),
      produced: {ResourceType.gold: 5, ResourceType.waterIce: 20},
      productionByPlanet: {
        MiningPlanetId.homeworld: {ResourceType.gold: 5},
        MiningPlanetId.lunarFrontier: {ResourceType.waterIce: 20},
      },
      fullSites: {
        MiningSiteId.heliumMare,
        MiningSiteId.frozenBasin,
        MiningSiteId.titaniumHighlands,
      },
      wasOfflineCapped: false,
    );
    await tester.pumpWidget(
      _app(
        Scaffold(
          body: OfflineReturnSheet(
            summary: nonActiveAllFullSummary,
            content: content,
            state: _state(), // active is homeworld
            onSellCargo: () {},
          ),
        ),
      ),
    );
    await tester.pump();
    final lunarCard = find.byKey(
      const Key('offline-return-planet-lunarFrontier'),
    );
    expect(
      find.descendant(
        of: lunarCard,
        matching: find.text('All 3 sites full · sell to resume'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(of: homeworld, matching: find.text('+5.0')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: lunar, matching: find.text('+20.0')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('SELL ALL reports the all-unlocked-planet sale total', (
    tester,
  ) async {
    final content = MiningContentRegistry.stellarMining();
    const summary = OfflineProductionSummary(
      elapsedAway: Duration(hours: 1),
      elapsedUsed: Duration(hours: 1),
      produced: {ResourceType.gold: 5, ResourceType.waterIce: 20},
      productionByPlanet: {
        MiningPlanetId.homeworld: {ResourceType.gold: 5},
        MiningPlanetId.lunarFrontier: {ResourceType.waterIce: 20},
      },
      fullSites: {},
      wasOfflineCapped: false,
    );
    final state = _state(
      unlockedPlanets: {MiningPlanetId.homeworld, MiningPlanetId.lunarFrontier},
      sites: {
        MiningSiteId.landingBasin: _site(stored: 105),
        MiningSiteId.frozenBasin: _site(stored: 20),
      },
    );

    await tester.pumpWidget(
      _app(
        Scaffold(
          body: OfflineReturnSheet(
            summary: summary,
            content: content,
            state: state,
            onSellCargo: () {},
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('SELL ALL · +540'), findsOneWidget);
    expect(
      find.bySemanticsLabel('Sell all cargo for 540 cash.'),
      findsOneWidget,
    );
  });

  testWidgets('SELL ALL names the kept resource and value from the plan', (
    tester,
  ) async {
    final content = MiningContentRegistry.stellarMining();
    const summary = OfflineProductionSummary(
      elapsedAway: Duration(hours: 1),
      elapsedUsed: Duration(hours: 1),
      produced: {ResourceType.coal: 12},
      productionByPlanet: {
        MiningPlanetId.homeworld: {ResourceType.coal: 12},
      },
      fullSites: {},
      wasOfflineCapped: false,
    );
    final state = _state(
      sites: {MiningSiteId.carbonRidge: _site(stored: 22)},
      keep: {ResourceType.coal: 12},
    );
    final plan = MiningSalePlan.of(content, state);
    final sale = MiningSaleAffordance.from(isBusy: false, plan: plan);

    expect(plan.kept, {ResourceType.coal: 12});
    expect(plan.revenue, 30);
    expect(sale.label, 'Sell for 30 cash, keep 12 Coal.');

    await tester.pumpWidget(
      _app(
        Scaffold(
          body: OfflineReturnSheet(
            summary: summary,
            content: content,
            state: state,
            onSellCargo: () {},
          ),
        ),
      ),
    );
    await tester.pump();

    expect(
      find.text('SELL ALL · +${formatMiningCash(sale.projectedValue)}'),
      findsOneWidget,
    );
    expect(find.bySemanticsLabel(sale.label), findsOneWidget);
  });

  testWidgets('a display refresh updates the live Sell footer but not report', (
    tester,
  ) async {
    final content = MiningContentRegistry.stellarMining();
    const summary = OfflineProductionSummary(
      elapsedAway: Duration(hours: 1),
      elapsedUsed: Duration(hours: 1),
      produced: {ResourceType.gold: 5},
      productionByPlanet: {
        MiningPlanetId.homeworld: {ResourceType.gold: 5},
      },
      fullSites: {},
      wasOfflineCapped: false,
    );
    final opening = _state(
      sites: {MiningSiteId.landingBasin: _site(stored: 10)},
      keep: {ResourceType.gold: 10},
    );
    final live = ValueNotifier<MiningSave>(opening);
    addTearDown(live.dispose);

    await tester.pumpWidget(
      _app(
        Scaffold(
          body: OfflineReturnSheet(
            summary: summary,
            content: content,
            state: opening,
            liveState: live,
            onSellCargo: () {},
          ),
        ),
      ),
    );
    await tester.pump();

    expect(
      tester
          .widget<Text>(find.byKey(const Key('offline-return-sale-homeworld')))
          .data,
      '40',
    );
    expect(find.text('SELL ALL · +0'), findsOneWidget);
    expect(
      find.bySemanticsLabel('Sell for 0 cash, keep 10 Gold.'),
      findsOneWidget,
    );

    live.value = live.value.copyWith(
      sites: {
        ...live.value.sites,
        MiningSiteId.landingBasin: _site(stored: 20),
      },
    );
    await tester.pump();

    // The report stays anchored to the opening state; only the footer moves.
    expect(
      tester
          .widget<Text>(find.byKey(const Key('offline-return-sale-homeworld')))
          .data,
      '40',
    );
    expect(find.text('SELL ALL · +40'), findsOneWidget);
    expect(
      find.bySemanticsLabel('Sell for 40 cash, keep 10 Gold.'),
      findsOneWidget,
    );
  });

  testWidgets('an empty dry-fleet return disables Sell over another sheet', (
    tester,
  ) async {
    final content = MiningContentRegistry.stellarMining();
    final landing = content.site(MiningSiteId.landingBasin);
    final rigCell = firstPlayableCell(landing);
    final dryIndex = landing.deposits.indexOf(
      uniqueAdjacentDeposit(deposits: landing.deposits, cell: rigCell)!,
    );
    final state = _state(
      sites: {
        MiningSiteId.landingBasin: SiteProgress(
          stage: MiningSiteStage.built,
          commissioned: false,
          storedAmount: 0,
          rigPlacements: [MiningRigPlacement(tier: RigTier.t1, cell: rigCell)],
          mines: [
            for (var index = 0; index < landing.deposits.length; index++)
              index == dryIndex
                  ? MineProgress(
                      remainingHp: 0,
                      refillAtUtc: _now.add(const Duration(hours: 2)),
                      everExhausted: true,
                    )
                  : const MineProgress(),
          ],
        ),
      },
    );
    const summary = OfflineProductionSummary(
      elapsedAway: Duration(minutes: 10),
      elapsedUsed: Duration(minutes: 10),
      produced: {},
      productionByPlanet: {},
      fullSites: {},
      wasOfflineCapped: false,
    );
    expect(
      OfflineReturnSheet.needsAttention(
        summary: summary,
        content: content,
        state: state,
      ),
      isTrue,
    );
    var sales = 0;

    await tester.pumpWidget(
      _app(
        Builder(
          builder: (context) => Scaffold(
            body: OutlinedButton(
              key: const Key('open-under-sheet'),
              onPressed: () => showModalBottomSheet<void>(
                context: context,
                builder: (sheetContext) => SizedBox(
                  key: const Key('under-sheet'),
                  height: 220,
                  child: Center(
                    child: OutlinedButton(
                      key: const Key('open-return'),
                      onPressed: () => showModalBottomSheet<void>(
                        context: sheetContext,
                        isScrollControlled: true,
                        builder: (_) => OfflineReturnSheet(
                          summary: summary,
                          content: content,
                          state: state,
                          onSellCargo: () => sales++,
                        ),
                      ),
                      child: const Text('open return'),
                    ),
                  ),
                ),
              ),
              child: const Text('open under sheet'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const Key('open-under-sheet')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('under-sheet')), findsOneWidget);

    await tester.tap(find.byKey(const Key('open-return')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('under-sheet')), findsOneWidget);
    expect(find.byKey(const Key('offline-return-sheet')), findsOneWidget);
    expect(
      find.byKey(const Key('offline-return-needs-landingBasin')),
      findsOneWidget,
    );
    final button = find.byKey(const Key('offline-return-sell-all'));
    expect(tester.widget<OutlinedButton>(button).onPressed, isNull);
    expect(find.bySemanticsLabel('No cargo to sell.'), findsOneWidget);

    await tester.tap(button, warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(sales, 0);
    expect(find.byKey(const Key('offline-return-sheet')), findsOneWidget);
    expect(find.byKey(const Key('under-sheet')), findsOneWidget);
  });

  testWidgets('zero cargo with excess stock keeps Sell enabled', (
    tester,
  ) async {
    final content = MiningContentRegistry.stellarMining();
    const summary = OfflineProductionSummary(
      elapsedAway: Duration(hours: 1),
      elapsedUsed: Duration(hours: 1),
      produced: {},
      productionByPlanet: {},
      fullSites: {},
      wasOfflineCapped: false,
    );
    final state = _state(
      stock: {ResourceType.gold: 300},
      keep: {ResourceType.gold: 0},
    );
    var sales = 0;

    await tester.pumpWidget(
      _app(
        Scaffold(
          body: OfflineReturnSheet(
            summary: summary,
            content: content,
            state: state,
            onSellCargo: () => sales++,
          ),
        ),
      ),
    );
    await tester.pump();

    final button = find.byKey(const Key('offline-return-sell-all'));
    expect(tester.widget<OutlinedButton>(button).onPressed, isNotNull);
    expect(find.text('SELL ALL · +1,200'), findsOneWidget);
    expect(
      find.bySemanticsLabel('Sell for 1,200 cash, 300 Gold from stock.'),
      findsOneWidget,
    );
    await tester.tap(button);
    await tester.pump();
    expect(sales, 1);
  });

  testWidgets('SELL ALL pops the sheet before invoking the sale once', (
    tester,
  ) async {
    final content = MiningContentRegistry.stellarMining();
    const summary = OfflineProductionSummary(
      elapsedAway: Duration(hours: 1),
      elapsedUsed: Duration(hours: 1),
      produced: {ResourceType.gold: 5},
      productionByPlanet: {
        MiningPlanetId.homeworld: {ResourceType.gold: 5},
      },
      fullSites: {},
      wasOfflineCapped: false,
    );
    final state = _state(
      sites: {MiningSiteId.landingBasin: _site(stored: 105)},
    );
    var sales = 0;
    var routeCurrentAtCallback = true;
    ModalRoute<dynamic>? sheetRoute;

    await tester.pumpWidget(
      _app(
        Builder(
          builder: (context) => Scaffold(
            body: OutlinedButton(
              key: const Key('open-return'),
              onPressed: () => showModalBottomSheet<void>(
                context: context,
                isScrollControlled: true,
                builder: (sheetContext) {
                  sheetRoute = ModalRoute.of(sheetContext);
                  return OfflineReturnSheet(
                    summary: summary,
                    content: content,
                    state: state,
                    onSellCargo: () {
                      sales++;
                      routeCurrentAtCallback = sheetRoute?.isCurrent ?? true;
                    },
                  );
                },
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const Key('open-return')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const Key('offline-return-sheet')), findsOneWidget);

    await tester.tap(find.byKey(const Key('offline-return-sell-all')));
    expect(sales, 1);
    expect(routeCurrentAtCallback, isFalse);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('offline-return-sheet')), findsNothing);
  });

  testWidgets('SELL ALL is a semantic button whose tap sells once', (
    tester,
  ) async {
    final content = MiningContentRegistry.stellarMining();
    const summary = OfflineProductionSummary(
      elapsedAway: Duration(hours: 1),
      elapsedUsed: Duration(hours: 1),
      produced: {ResourceType.gold: 5},
      productionByPlanet: {
        MiningPlanetId.homeworld: {ResourceType.gold: 5},
      },
      fullSites: {},
      wasOfflineCapped: false,
    );
    var sales = 0;

    await tester.pumpWidget(
      _app(
        Builder(
          builder: (context) => Scaffold(
            body: OutlinedButton(
              key: const Key('open-return'),
              onPressed: () => showModalBottomSheet<void>(
                context: context,
                isScrollControlled: true,
                builder: (_) => OfflineReturnSheet(
                  summary: summary,
                  content: content,
                  state: _state(
                    sites: {MiningSiteId.landingBasin: _site(stored: 105)},
                  ),
                  onSellCargo: () => sales++,
                ),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const Key('open-return')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    final semantics = tester.ensureSemantics();

    final node = tester
        .getSemantics(find.bySemanticsLabel('Sell all cargo for 420 cash.'))
        .getSemanticsData();
    expect(node.flagsCollection.isButton, isTrue);
    expect(node.hasAction(SemanticsAction.tap), isTrue);

    tester.semantics.performAction(
      find.semantics.byLabel('Sell all cargo for 420 cash.'),
      SemanticsAction.tap,
    );
    expect(sales, 1);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('offline-return-sheet')), findsNothing);
    semantics.dispose();
  });

  testWidgets('the continue action pops without selling', (tester) async {
    final content = MiningContentRegistry.stellarMining();
    const summary = OfflineProductionSummary(
      elapsedAway: Duration(hours: 1),
      elapsedUsed: Duration(hours: 1),
      produced: {ResourceType.gold: 5},
      productionByPlanet: {
        MiningPlanetId.homeworld: {ResourceType.gold: 5},
      },
      fullSites: {},
      wasOfflineCapped: false,
    );
    var sales = 0;

    await tester.pumpWidget(
      _app(
        Builder(
          builder: (context) => Scaffold(
            body: OutlinedButton(
              key: const Key('open-return'),
              onPressed: () => showModalBottomSheet<void>(
                context: context,
                isScrollControlled: true,
                builder: (_) => OfflineReturnSheet(
                  summary: summary,
                  content: content,
                  state: _state(
                    sites: {MiningSiteId.landingBasin: _site(stored: 105)},
                  ),
                  onSellCargo: () => sales++,
                ),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const Key('open-return')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    await tester.tap(find.bySemanticsLabel('Continue mining'));
    await tester.pumpAndSettle();

    expect(sales, 0);
    expect(find.byKey(const Key('offline-return-sheet')), findsNothing);
  });

  for (final scale in const [1.0, 1.3]) {
    testWidgets('the all-full warning scrolls fully clear of the footer at '
        '360x640 and ${scale}x text', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 640);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      final content = MiningContentRegistry.stellarMining();
      const summary = OfflineProductionSummary(
        elapsedAway: Duration(hours: 1),
        elapsedUsed: Duration(hours: 1),
        produced: {ResourceType.gold: 5},
        productionByPlanet: {
          MiningPlanetId.homeworld: {ResourceType.gold: 5},
        },
        fullSites: {
          MiningSiteId.landingBasin,
          MiningSiteId.carbonRidge,
          MiningSiteId.graniteCrater,
        },
        wasOfflineCapped: false,
      );
      await tester.pumpWidget(
        _app(
          MediaQuery(
            data: MediaQueryData(textScaler: TextScaler.linear(scale)),
            child: Scaffold(
              body: OfflineReturnSheet(
                summary: summary,
                content: content,
                state: _state(),
                onSellCargo: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      final warning = find.text('All 3 sites full · sell to resume');
      expect(warning, findsOneWidget);
      final footerTop = tester
          .getRect(find.byKey(const Key('offline-return-footer')))
          .top;
      for (var i = 0; i < 10; i++) {
        if (tester.getRect(warning).bottom <= footerTop) break;
        await tester.drag(
          find.byKey(const Key('offline-return-scroll')),
          const Offset(0, -60),
        );
        await tester.pump();
      }
      final rect = tester.getRect(warning);
      expect(rect.top, greaterThanOrEqualTo(0));
      expect(rect.bottom, lessThanOrEqualTo(footerTop));
      expect(warning.hitTestable(), findsOneWidget);
      expect(
        find.bySemanticsLabel('All 3 sites full · sell to resume'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });
  }

  for (final size in const [Size(360, 640), Size(390, 844)]) {
    testWidgets('pins the footer below all five planet reports at '
        '${size.width.toInt()}x${size.height.toInt()}', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(
        _app(
          Scaffold(
            body: OfflineReturnSheet(
              summary: _fivePlanetSummary,
              content: MiningContentRegistry.stellarMining(),
              state: _state(),
              onSellCargo: () {},
            ),
          ),
        ),
      );
      await tester.pump();

      final scroll = tester.getRect(
        find.byKey(const Key('offline-return-scroll')),
      );
      final footer = tester.getRect(
        find.byKey(const Key('offline-return-footer')),
      );
      // The fixed footer and the scrolling viewport never share pixels.
      expect(scroll.bottom, lessThanOrEqualTo(footer.top));
      expect(footer.bottom, size.height);
      expect(
        tester.getRect(find.byKey(const Key('mining-cash-chip'))).top,
        greaterThanOrEqualTo(0),
      );
      expect(
        find.byKey(const Key('offline-return-sell-all')).hitTestable(),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('offline-return-next-action')).hitTestable(),
        findsOneWidget,
      );
      for (final planet in MiningPlanetId.values) {
        expect(
          find.byKey(Key('offline-return-planet-${planet.name}')),
          findsOneWidget,
        );
      }

      // Every planet report is reachable by scrolling the list only.
      await tester.ensureVisible(find.text('Sulfur'));
      await tester.pump();
      expect(find.text('Sulfur').hitTestable(), findsOneWidget);
      final lastReport = find.byKey(
        const Key('offline-return-planet-ioFrontier'),
      );
      expect(tester.getRect(lastReport).bottom, lessThanOrEqualTo(footer.top));
      expect(find.byKey(const Key('offline-return-sell-all')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('SELL ALL and continue stay pinned and unchanged at '
        '${size.width.toInt()}x${size.height.toInt()}', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      var sales = 0;

      Future<void> openSheet() async {
        await tester.pumpWidget(
          _app(
            Builder(
              builder: (context) => Scaffold(
                body: OutlinedButton(
                  key: const Key('open-return'),
                  onPressed: () => showModalBottomSheet<void>(
                    context: context,
                    isScrollControlled: true,
                    builder: (_) => OfflineReturnSheet(
                      summary: _fivePlanetSummary,
                      content: MiningContentRegistry.stellarMining(),
                      state: _state(
                        sites: {MiningSiteId.landingBasin: _site(stored: 10)},
                      ),
                      onSellCargo: () => sales++,
                    ),
                  ),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.byKey(const Key('open-return')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
      }

      await openSheet();
      final sellAll = find.byKey(const Key('offline-return-sell-all'));
      expect(sellAll.hitTestable(), findsOneWidget);
      await tester.tap(sellAll);
      expect(sales, 1);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('offline-return-sheet')), findsNothing);

      await openSheet();
      await tester.tap(find.bySemanticsLabel('Continue mining'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('offline-return-sheet')), findsNothing);
      expect(sales, 1);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('keeps the pinned footer clear of the bottom safe-area inset', (
    tester,
  ) async {
    const padBottom = 34.0;
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    tester.view.padding = const FakeViewPadding(
      left: 0,
      top: 0,
      right: 0,
      bottom: padBottom,
    );
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      tester.view.resetPadding();
    });

    await tester.pumpWidget(
      _app(
        Scaffold(
          body: OfflineReturnSheet(
            summary: _fivePlanetSummary,
            content: MiningContentRegistry.stellarMining(),
            state: _state(),
            onSellCargo: () {},
          ),
        ),
      ),
    );
    await tester.pump();

    expect(
      tester.getRect(find.byKey(const Key('offline-return-sell-all'))).bottom,
      lessThanOrEqualTo(844 - padBottom),
    );
    expect(
      tester
          .getRect(find.byKey(const Key('offline-return-next-action')))
          .bottom,
      lessThanOrEqualTo(844 - padBottom),
    );
    expect(
      tester.getRect(find.byKey(const Key('offline-return-footer'))).bottom,
      844,
    );
    expect(tester.takeException(), isNull);
  });

  for (final size in const [Size(360, 640), Size(390, 844)]) {
    testWidgets('starts the portrait report viewport below the cash chip at '
        '${size.width.toInt()}x${size.height.toInt()}', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await _expectPortraitReportViewport(tester, size);
    });

    testWidgets('keeps the portrait report viewport inside nonzero safe-area '
        'insets at ${size.width.toInt()}x${size.height.toInt()}', (
      tester,
    ) async {
      const padBottom = 34.0;
      const padTop = 44.0;
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      tester.view.padding = const FakeViewPadding(
        top: padTop,
        bottom: padBottom,
      );
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        tester.view.resetPadding();
      });

      await _expectPortraitReportViewport(tester, size, padTop: padTop);
      expect(
        tester.getRect(find.byKey(const Key('mining-cash-chip'))).top,
        greaterThanOrEqualTo(padTop),
      );
      expect(
        tester.getRect(find.byKey(const Key('offline-return-sell-all'))).bottom,
        lessThanOrEqualTo(size.height - padBottom),
      );
      expect(
        tester.getRect(find.byKey(const Key('offline-return-footer'))).bottom,
        size.height,
      );
    });
  }

  testWidgets('keeps landscape reports in a separate column clear of the cash '
      'chip and has no portrait scroll or footer keys', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(874, 402);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      _app(
        Scaffold(
          body: OfflineReturnSheet(
            summary: _fivePlanetSummary,
            content: MiningContentRegistry.stellarMining(),
            state: _state(),
            onSellCargo: () {},
          ),
        ),
      ),
    );
    await tester.pump();

    final chip = tester.getRect(find.byKey(const Key('mining-cash-chip')));
    expect(find.byKey(const Key('offline-return-scroll')), findsNothing);
    expect(find.byKey(const Key('offline-return-footer')), findsNothing);
    for (final planet in MiningPlanetId.values) {
      final rect = tester.getRect(
        find.byKey(Key('offline-return-planet-${planet.name}')),
      );
      expect(rect.left, greaterThan(chip.right));
      expect(rect.overlaps(chip), isFalse);
    }
    expect(chip.bottom, lessThanOrEqualTo(402));
    expect(tester.takeException(), isNull);
  });

  group('Needs you', () {
    final content = MiningContentRegistry.stellarMining();
    final landing = content.site(MiningSiteId.landingBasin);

    MiningRigPlacement rigOn(MiningSiteDefinition site, int deposit) =>
        MiningRigPlacement(
          tier: RigTier.t1,
          cell: site.perimeterCellsByDeposit[site.deposits[deposit]]!.first,
        );

    List<MineProgress> dryPockets(Iterable<int> dry) => [
      for (var index = 0; index < MiningContentRegistry.minesPerSite; index++)
        dry.contains(index)
            ? MineProgress(
                remainingHp: 0,
                refillAtUtc: _now.add(const Duration(hours: 2)),
                everExhausted: true,
              )
            : const MineProgress(),
    ];

    // Landing Basin: both staffed pockets dry (two idle rigs, two dry mines).
    // Carbon Ridge: one unstaffed dry pocket. Granite Crater stays locked.
    MiningSave idleState() => _state(
      sites: {
        MiningSiteId.landingBasin: SiteProgress(
          stage: MiningSiteStage.built,
          commissioned: false,
          storedAmount: 4,
          rigPlacements: [rigOn(landing, 0), rigOn(landing, 1)],
          mines: dryPockets([0, 1]),
        ),
        MiningSiteId.carbonRidge: SiteProgress(
          stage: MiningSiteStage.built,
          commissioned: false,
          storedAmount: 0,
          rigPlacements: const [],
          mines: dryPockets([2]),
        ),
      },
    );

    const idleSummary = OfflineProductionSummary(
      elapsedAway: Duration(hours: 3),
      elapsedUsed: Duration(hours: 3),
      produced: {ResourceType.gold: 4},
      productionByPlanet: {
        MiningPlanetId.homeworld: {ResourceType.gold: 4},
      },
      fullSites: {},
      wasOfflineCapped: false,
      openedBands: {MiningSiteId.landingBasin: MiningBand.seams},
    );

    Future<void> pumpSheet(
      WidgetTester tester,
      Size size, {
      required OfflineProductionSummary summary,
      required MiningSave state,
      double textScale = 1,
    }) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      await tester.pumpWidget(
        _app(
          Builder(
            builder: (context) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: TextScaler.linear(textScale)),
              child: Scaffold(
                body: OfflineReturnSheet(
                  summary: summary,
                  content: content,
                  state: state,
                  onSellCargo: () {},
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
    }

    for (final size in const [Size(360, 640), Size(390, 844), Size(874, 402)]) {
      testWidgets('lists idle rigs, dry mines and an opened band at '
          '${size.width.toInt()}x${size.height.toInt()}', (tester) async {
        await pumpSheet(tester, size, summary: idleSummary, state: idleState());

        final needs = find.byKey(const Key('offline-return-needs-you'));
        await tester.ensureVisible(needs);
        await tester.pump();
        expect(
          find.descendant(of: needs, matching: find.text('NEEDS YOU')),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byKey(const Key('offline-return-needs-landingBasin')),
            matching: find.text('Landing Basin'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byKey(const Key('offline-return-needs-landingBasin')),
            matching: find.text('2 rigs idle · 2 mines dry · seams opened'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byKey(const Key('offline-return-needs-carbonRidge')),
            matching: find.text('1 mine dry'),
          ),
          findsOneWidget,
        );
        // A locked site and a healthy one never appear.
        expect(
          find.byKey(const Key('offline-return-needs-graniteCrater')),
          findsNothing,
        );
        // The block is reachable inside the screen, and a planet with two of
        // its three sites unlocked reports that.
        final rect = tester.getRect(needs);
        expect(rect.left, greaterThanOrEqualTo(0));
        expect(rect.right, lessThanOrEqualTo(size.width));
        expect(find.text('2 OF 3 SITES'), findsOneWidget);
        expect(find.text('3 SITES'), findsNothing);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('counts only built sites in the planet header', (tester) async {
      final base = idleState();
      final surveyed = base.copyWith(
        sites: {
          ...base.sites,
          MiningSiteId.carbonRidge: base.sites[MiningSiteId.carbonRidge]!
              .copyWith(stage: MiningSiteStage.surveyed),
        },
      );

      await pumpSheet(
        tester,
        const Size(360, 640),
        summary: idleSummary,
        state: surveyed,
      );
      await tester.ensureVisible(
        find.byKey(const Key('offline-return-needs-you')),
      );
      await tester.pump();

      expect(find.text('1 OF 3 SITES'), findsOneWidget);
      expect(
        find.byKey(const Key('offline-return-needs-carbonRidge')),
        findsNothing,
      );
    });

    testWidgets('keeps every row inside the block at 360x640 and scale 1.3', (
      tester,
    ) async {
      await pumpSheet(
        tester,
        const Size(360, 640),
        summary: idleSummary,
        state: idleState(),
        textScale: 1.3,
      );
      final needs = find.byKey(const Key('offline-return-needs-you'));
      await tester.ensureVisible(needs);
      await tester.pump();
      final block = tester.getRect(needs);
      for (final key in const [
        'offline-return-needs-landingBasin',
        'offline-return-needs-carbonRidge',
      ]) {
        final row = tester.getRect(find.byKey(Key(key)));
        expect(row.left, greaterThanOrEqualTo(block.left));
        expect(row.right, lessThanOrEqualTo(block.right));
        expect(row.bottom, lessThanOrEqualTo(block.bottom));
      }
      expect(tester.takeException(), isNull);
    });

    // The block's border (1) and padding (14) sit inside its rect.
    Rect innerOf(WidgetTester tester) => tester
        .getRect(find.byKey(const Key('offline-return-needs-you')))
        .deflate(15);

    Rect rowText(WidgetTester tester, String siteKey, String text) =>
        tester.getRect(
          find.descendant(
            of: find.byKey(Key('offline-return-needs-$siteKey')),
            matching: find.text(text),
          ),
        );

    testWidgets('a row that fits one line pins its detail to the right edge', (
      tester,
    ) async {
      await pumpSheet(
        tester,
        const Size(390, 844),
        summary: idleSummary,
        state: idleState(),
      );
      await tester.ensureVisible(
        find.byKey(const Key('offline-return-needs-you')),
      );
      await tester.pump();
      final inner = innerOf(tester);
      final name = rowText(tester, 'carbonRidge', 'Carbon Ridge');
      final detail = rowText(tester, 'carbonRidge', '1 mine dry');
      expect(name.left, moreOrLessEquals(inner.left, epsilon: .01));
      expect(detail.right, moreOrLessEquals(inner.right, epsilon: .01));
      // Same line: the detail sits beside the name, not under it.
      expect(detail.left, greaterThan(name.right));
      expect(detail.top, lessThan(name.bottom));
      expect(tester.takeException(), isNull);
    });

    testWidgets('a row that cannot fit one line drops its detail below the '
        'name at 360x640 and scale 1.3', (tester) async {
      await pumpSheet(
        tester,
        const Size(360, 640),
        summary: idleSummary,
        state: idleState(),
        textScale: 1.3,
      );
      await tester.ensureVisible(
        find.byKey(const Key('offline-return-needs-you')),
      );
      await tester.pump();
      final inner = innerOf(tester);
      final name = rowText(tester, 'landingBasin', 'Landing Basin');
      final detail = rowText(
        tester,
        'landingBasin',
        '2 rigs idle · 2 mines dry · seams opened',
      );
      expect(name.left, moreOrLessEquals(inner.left, epsilon: .01));
      expect(detail.top, greaterThanOrEqualTo(name.bottom));
      expect(detail.left, greaterThanOrEqualTo(inner.left));
      expect(detail.right, lessThanOrEqualTo(inner.right + .01));
      expect(tester.takeException(), isNull);
    });

    for (final size in const [Size(390, 844), Size(874, 402)]) {
      testWidgets('the Next line points at idle rigs before selling at '
          '${size.width.toInt()}x${size.height.toInt()}', (tester) async {
        await pumpSheet(tester, size, summary: idleSummary, state: idleState());
        expect(
          tester
              .widget<Text>(find.byKey(const Key('offline-return-next-action')))
              .data,
          'Next: move idle rigs to a working mine, then sell.',
        );
        final next = tester.getRect(
          find.byKey(const Key('offline-return-next-action')),
        );
        expect(next.right, lessThanOrEqualTo(size.width));
        expect(next.bottom, lessThanOrEqualTo(size.height));
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('dry mines without idle rigs keep the sell Next line', (
      tester,
    ) async {
      await pumpSheet(
        tester,
        const Size(390, 844),
        summary: idleSummary,
        state: _state(
          sites: {
            MiningSiteId.carbonRidge: SiteProgress(
              stage: MiningSiteStage.built,
              commissioned: false,
              storedAmount: 0,
              rigPlacements: const [],
              mines: dryPockets([2]),
            ),
          },
        ),
      );
      expect(find.text('1 mine dry'), findsOneWidget);
      expect(
        tester
            .widget<Text>(find.byKey(const Key('offline-return-next-action')))
            .data,
        'Next: sell cargo, or fill a free cell.',
      );
    });

    testWidgets('a healthy return shows no block and the sell Next line', (
      tester,
    ) async {
      await pumpSheet(
        tester,
        const Size(390, 844),
        summary: _fivePlanetSummary,
        state: _state(),
      );
      expect(find.byKey(const Key('offline-return-needs-you')), findsNothing);
      expect(
        tester
            .widget<Text>(find.byKey(const Key('offline-return-next-action')))
            .data,
        'Next: sell cargo, or fill a free cell.',
      );
    });

    testWidgets('an all-unlocked planet keeps the plain site count', (
      tester,
    ) async {
      await pumpSheet(
        tester,
        const Size(390, 844),
        summary: idleSummary,
        state: _state(
          sites: {
            for (final id in [
              MiningSiteId.landingBasin,
              MiningSiteId.carbonRidge,
              MiningSiteId.graniteCrater,
            ])
              id: _site(),
          },
        ),
      );
      expect(find.text('3 SITES'), findsOneWidget);
      expect(find.textContaining(' OF 3'), findsNothing);
    });
  });
}

const _fivePlanetSummary = OfflineProductionSummary(
  elapsedAway: Duration(hours: 8),
  elapsedUsed: Duration(hours: 8),
  produced: {
    ResourceType.gold: 10,
    ResourceType.waterIce: 20,
    ResourceType.ironOre: 30,
    ResourceType.nickelOre: 40,
    ResourceType.sulfur: 50,
  },
  productionByPlanet: {
    MiningPlanetId.homeworld: {ResourceType.gold: 10},
    MiningPlanetId.lunarFrontier: {ResourceType.waterIce: 20},
    MiningPlanetId.marsFrontier: {ResourceType.ironOre: 30},
    MiningPlanetId.ceresFrontier: {ResourceType.nickelOre: 40},
    MiningPlanetId.ioFrontier: {ResourceType.sulfur: 50},
  },
  fullSites: {},
  wasOfflineCapped: false,
);
