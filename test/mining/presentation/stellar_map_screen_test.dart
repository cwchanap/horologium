import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:horologium/mining/mining_content.dart';
import 'package:horologium/mining/mining_progression_views.dart';
import 'package:horologium/mining/mining_state.dart';
import 'package:horologium/mining/presentation/mining_hex.dart';
import 'package:horologium/mining/presentation/mining_navigation.dart';
import 'package:horologium/mining/presentation/mining_theme.dart';
import 'package:horologium/mining/presentation/stellar_map_screen.dart';

import '../../support/test_fonts.dart';

final _content = MiningContentRegistry.stellarMining();
final _start = DateTime.utc(2026, 8, 27, 12);

SiteProgress _progress({
  MiningSiteStage stage = MiningSiteStage.prospect,
  bool commissioned = false,
  double storedAmount = 0,
  List<MiningRigPlacement> rigs = const [],
}) => SiteProgress(
  stage: stage,
  commissioned: commissioned,
  storedAmount: storedAmount,
  rigPlacements: rigs,
);

MiningSave _stateWith({
  int? cash,
  TechnologyLevels? technology,
  Set<MiningPlanetId>? unlockedPlanets,
  MiningPlanetId? activePlanet,
  Map<MiningSiteId, SiteProgress>? sites,
}) {
  final initial = MiningSave.initial(nowUtc: _start);
  return initial.copyWith(
    cash: cash,
    technology: technology,
    unlockedPlanetIds: unlockedPlanets,
    activePlanetId: activePlanet,
    sites: sites == null ? null : {...initial.sites, ...sites},
  );
}

/// Every authored site commissioned, so the final planet is mastered and
/// the Relaunch card is unlocked.
MiningSave _masteredSave() => _stateWith(
  unlockedPlanets: {...MiningPlanetId.values},
  activePlanet: MiningPlanetId.values.last,
  sites: {
    for (final planet in MiningPlanetId.values)
      for (final site in _content.planet(planet).sites)
        site.id: _progress(stage: MiningSiteStage.built, commissioned: true),
  },
);

/// The shell's Material body style above the map: Orbitron metrics, matching
/// production rather than the square test fallback font.
const _productionBodyTextStyle = TextStyle(
  fontFamily: 'Orbitron',
  fontSize: 14,
  letterSpacing: .25,
);

Future<void> _pumpMap(
  WidgetTester tester, {
  required StellarMapView view,
  ValueChanged<MiningPlanetId>? onUnlock,
  ValueChanged<MiningPlanetId>? onTravel,
  VoidCallback? onRelaunch,
  ValueChanged<MiningNavigationDestination>? onDestinationSelected,
  Size viewport = const Size(360, 640),
  EdgeInsets padding = EdgeInsets.zero,
  TextStyle? bodyTextStyle,
  bool materialShell = false,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = viewport;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
  final screen = StellarMapScreen(
    view: view,
    content: _content,
    onUnlock: onUnlock ?? (_) {},
    onTravel: onTravel ?? (_) {},
    onRelaunch: onRelaunch ?? () {},
    onDestinationSelected: onDestinationSelected ?? (_) {},
  );
  final Widget home;
  if (materialShell) {
    home = Scaffold(body: screen);
  } else if (bodyTextStyle != null) {
    home = DefaultTextStyle(style: bodyTextStyle, child: screen);
  } else {
    home = screen;
  }
  await tester.pumpWidget(
    MediaQuery(
      data: MediaQueryData(
        textScaler: const TextScaler.linear(1.3),
        padding: padding,
      ),
      child: MaterialApp(
        theme: ThemeData(brightness: Brightness.dark, fontFamily: 'Orbitron'),
        // The shell's Material supplies the production body text style.
        home: home,
      ),
    ),
  );
  await tester.pump();
}

/// The displayed name paragraph must render in full and end before the
/// planet artwork begins, and the card must keep its authored height.
Future<void> _expectNameClearOfArt(
  WidgetTester tester,
  MiningPlanetId planet, {
  bool? isActive,
}) async {
  final card = find.byKey(Key('mining-stellar-map-planet-${planet.name}'));
  await tester.ensureVisible(card);
  await tester.pump();

  final name = find.descendant(
    of: card,
    matching: find.text(_content.planet(planet).name),
  );
  expect(name, findsOneWidget);
  final paragraph = tester.renderObject<RenderParagraph>(name);
  final art = tester.getRect(
    find.byKey(Key('mining-stellar-map-planet-${planet.name}-art')),
  );
  final nameRect = tester.getRect(name);
  expect(
    nameRect.overlaps(art),
    isFalse,
    reason: '${_content.planet(planet).name} paints over its planet art',
  );
  expect(
    paragraph.size.width,
    greaterThanOrEqualTo(paragraph.getMaxIntrinsicWidth(double.infinity) - .5),
    reason: '${_content.planet(planet).name} must not wrap or clip',
  );
  final cardRect = tester.getRect(card);
  expect(cardRect.contains(nameRect.topLeft), isTrue);
  expect(cardRect.contains(nameRect.bottomRight - const Offset(1, 1)), isTrue);
  expect(
    tester.getSize(card).height,
    (isActive ?? planet == MiningPlanetId.homeworld) ? 264 : 290,
  );
}

void main() {
  setUpAll(loadProductionTestFonts);
  tearDownAll(restoreProductionFontsInWebTests);

  testWidgets('matches the authored 402x874 Stellar Map composition', (
    tester,
  ) async {
    final view = StellarMapView.from(
      state: MiningSave.initial(nowUtc: _start),
      content: _content,
    );
    await _pumpMap(
      tester,
      view: view,
      viewport: const Size(402, 874),
      materialShell: true,
    );

    expect(
      tester.getRect(
        find.byKey(const Key('mining-stellar-map-planet-homeworld')),
      ),
      const Rect.fromLTWH(14, 146, 374, 264),
    );
    expect(
      tester.getRect(
        find.byKey(const Key('mining-stellar-map-planet-homeworld-art')),
      ),
      const Rect.fromLTWH(242, 104, 172, 172),
    );
  });

  testWidgets('fresh map includes the prototype Mars teaser', (tester) async {
    final view = StellarMapView.from(
      state: MiningSave.initial(nowUtc: _start),
      content: _content,
    );
    await _pumpMap(tester, view: view, viewport: const Size(402, 874));

    expect(find.byKey(const Key('stellar-map-screen')), findsOneWidget);
    expect(find.byKey(const Key('stellar-map-scroll')), findsOneWidget);
    expect(
      find.byKey(const Key('mining-stellar-map-planet-homeworld')),
      findsOneWidget,
    );
    expect(
      find.byKey(const Key('mining-stellar-map-planet-lunarFrontier')),
      findsOneWidget,
    );
    expect(
      find.byKey(const Key('mining-stellar-map-planet-marsFrontier')),
      findsNothing,
    );
    expect(
      find.byKey(const Key('mining-stellar-map-teaser-marsFrontier')),
      findsOneWidget,
    );
    expect(find.text('Mars Frontier'), findsOneWidget);
    expect(
      find.byKey(const Key('stellar-map-site-lunarFrontier-frostShelf')),
      findsNothing,
    );
    expect(
      tester
          .getRect(
            find.byKey(const Key('mining-stellar-map-teaser-marsFrontier')),
          )
          .bottom,
      lessThan(775),
    );
    expect(
      tester.getRect(
        find.byKey(const Key('mining-stellar-map-teaser-marsFrontier')),
      ),
      const Rect.fromLTWH(14, 623, 374, 104),
    );
    expect(
      find.byKey(const Key('stellar-map-site-homeworld-landingBasin')),
      findsOneWidget,
    );
    expect(
      find.byKey(const Key('stellar-map-site-homeworld-carbonRidge')),
      findsOneWidget,
    );
    expect(
      find.byKey(const Key('stellar-map-site-homeworld-graniteCrater')),
      findsOneWidget,
    );
    expect(
      tester
          .widget<Image>(
            find.byKey(const Key('mining-stellar-map-planet-homeworld-art')),
          )
          .image,
      isA<AssetImage>(),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('keeps each planet globe inside its compact card', (
    tester,
  ) async {
    final view = StellarMapView.from(
      state: MiningSave.initial(nowUtc: _start),
      content: _content,
    );
    await _pumpMap(tester, view: view, viewport: const Size(430, 932));

    expect(find.byKey(const Key('stellar-map-route')), findsNothing);
    final homeworldArt = tester.widget<Image>(
      find.byKey(const Key('mining-stellar-map-planet-homeworld-art')),
    );
    expect(homeworldArt.fit, BoxFit.contain);
    expect(homeworldArt.opacity?.value, anyOf(isNull, equals(1)));
    expect(
      tester
          .getSize(
            find.byKey(const Key('mining-stellar-map-planet-homeworld-art')),
          )
          .shortestSide,
      greaterThanOrEqualTo(96),
    );
    final card = tester.getRect(
      find.byKey(const Key('mining-stellar-map-planet-homeworld')),
    );
    final art = tester.getRect(
      find.byKey(const Key('mining-stellar-map-planet-homeworld-art')),
    );
    expect(card.contains(art.center), isTrue);
    expect(card.height, lessThanOrEqualTo(270));
    expect(
      find.byKey(const Key('stellar-map-planet-homeworld-summary')),
      findsOneWidget,
    );
    expect(
      tester.widget(
        find.byKey(const Key('stellar-map-planet-homeworld-summary')),
      ),
      isA<Row>(),
    );
    expect(
      find.descendant(
        of: find.byKey(const Key('stellar-map-planet-homeworld-summary')),
        matching: find.text('0/3'),
      ),
      findsOneWidget,
    );
    expect(find.text('0.0/s'), findsOneWidget);
  });

  testWidgets('Lunar unlock shows exact Mars Frontier requirements and state', (
    tester,
  ) async {
    final view = StellarMapView.from(
      state: _stateWith(
        unlockedPlanets: {
          MiningPlanetId.homeworld,
          MiningPlanetId.lunarFrontier,
        },
      ),
      content: _content,
      isBusy: true,
    );
    await _pumpMap(tester, view: view);

    final mars = find.byKey(
      const Key('mining-stellar-map-planet-marsFrontier'),
    );
    expect(mars, findsOneWidget);
    expect(
      find.descendant(of: mars, matching: find.text('Mars Frontier')),
      findsOneWidget,
    );
    expect(
      find.bySemanticsLabel(RegExp(r'Mars Frontier.*locked')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: mars, matching: find.text('Homeworld sites 0/3')),
      findsNothing,
    );
    expect(
      find.descendant(of: mars, matching: find.text('0/3')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: mars, matching: find.text('LV 5')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: mars, matching: find.text('10.00M')),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: mars,
        matching: find.text('Finishing previous action…'),
      ),
      findsOneWidget,
    );
    expect(
      find.byKey(const Key('stellar-map-site-marsFrontier-ochreBasin')),
      findsNothing,
    );
    expect(
      find.byKey(const Key('stellar-map-site-marsFrontier-silicaDunes')),
      findsNothing,
    );
    expect(
      find.byKey(const Key('stellar-map-site-marsFrontier-cobaltChasm')),
      findsNothing,
    );
  });

  testWidgets('an unlocked paid planet keeps its cash requirement ticked', (
    tester,
  ) async {
    final view = StellarMapView.from(
      state: _stateWith(
        cash: 0,
        technology: const TechnologyLevels(surveying: 5),
        unlockedPlanets: {
          MiningPlanetId.homeworld,
          MiningPlanetId.lunarFrontier,
          MiningPlanetId.marsFrontier,
        },
        sites: {
          for (final site in _content.planet(MiningPlanetId.homeworld).sites)
            site.id: _progress(
              stage: MiningSiteStage.built,
              commissioned: true,
            ),
          for (final site
              in _content.planet(MiningPlanetId.lunarFrontier).sites)
            site.id: _progress(
              stage: MiningSiteStage.built,
              commissioned: true,
            ),
        },
      ),
      content: _content,
    );
    await _pumpMap(tester, view: view);

    final mars = find.byKey(
      const Key('mining-stellar-map-planet-marsFrontier'),
    );
    await tester.ensureVisible(mars);
    await tester.pump();
    expect(
      find.descendant(
        of: mars,
        matching: find.bySemanticsLabel(RegExp(r'^10\.00M cash, satisfied')),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: mars,
        matching: find.bySemanticsLabel(
          RegExp(r'^Lunar Frontier sites 3/3, satisfied'),
        ),
      ),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'locked card keeps requirements and busy notice above its action',
    (tester) async {
      // Three requirements and a busy notice must fit above the action.
      final view = StellarMapView.from(
        state: _stateWith(
          unlockedPlanets: {
            MiningPlanetId.homeworld,
            MiningPlanetId.lunarFrontier,
          },
        ),
        content: _content,
        isBusy: true,
      );
      await _pumpMap(tester, view: view);

      final mars = find.byKey(
        const Key('mining-stellar-map-planet-marsFrontier'),
      );
      final requirementBottom = [
        tester
            .getRect(find.descendant(of: mars, matching: find.text('0/3')))
            .bottom,
        tester
            .getRect(find.descendant(of: mars, matching: find.text('LV 5')))
            .bottom,
        tester
            .getRect(find.descendant(of: mars, matching: find.text('10.00M')))
            .bottom,
        tester
            .getRect(
              find.descendant(
                of: mars,
                matching: find.text('Finishing previous action…'),
              ),
            )
            .bottom,
      ].reduce(math.max);
      final actionTop = tester
          .getRect(
            find.byKey(const Key('mining-stellar-map-unlock-marsFrontier')),
          )
          .top;
      expect(requirementBottom, lessThanOrEqualTo(actionTop));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('map forwards direct travel and unlock actions', (tester) async {
    final initial = MiningSave.initial(nowUtc: _start);
    final sites = <MiningSiteId, SiteProgress>{...initial.sites};
    for (final planet in [
      MiningPlanetId.homeworld,
      MiningPlanetId.lunarFrontier,
    ]) {
      for (final site in _content.planet(planet).sites) {
        sites[site.id] = _progress(
          stage: MiningSiteStage.built,
          commissioned: true,
        );
      }
    }
    final view = StellarMapView.from(
      state: _stateWith(
        cash: 16_000_000,
        technology: const TechnologyLevels(surveying: 5),
        unlockedPlanets: {
          MiningPlanetId.homeworld,
          MiningPlanetId.lunarFrontier,
        },
        sites: sites,
      ),
      content: _content,
    );
    final unlocked = <MiningPlanetId>[];
    final traveled = <MiningPlanetId>[];
    await _pumpMap(
      tester,
      view: view,
      onUnlock: unlocked.add,
      onTravel: traveled.add,
    );

    final marsUnlock = find.byKey(
      const Key('mining-stellar-map-unlock-marsFrontier'),
    );
    expect(marsUnlock, findsOneWidget);
    expect(tester.getSize(marsUnlock).height, greaterThanOrEqualTo(48));
    await tester.ensureVisible(marsUnlock);
    await tester.tap(marsUnlock);
    final lunarTravel = find.byKey(
      const Key('mining-stellar-map-travel-lunarFrontier'),
    );
    await tester.ensureVisible(lunarTravel);
    await tester.tap(lunarTravel);

    expect(unlocked, [MiningPlanetId.marsFrontier]);
    expect(traveled, [MiningPlanetId.lunarFrontier]);
  });

  for (final viewport in const [Size(360, 640), Size(390, 844)]) {
    testWidgets(
      'unlocked non-current planets pair a TRAVEL label beside a play-arrow '
      'hex at ${viewport.width.toInt()}x${viewport.height.toInt()}',
      (tester) async {
        final view = StellarMapView.from(
          state: _stateWith(
            unlockedPlanets: {
              MiningPlanetId.homeworld,
              MiningPlanetId.lunarFrontier,
            },
          ),
          content: _content,
        );
        await _pumpMap(tester, view: view, viewport: viewport);

        final homeworldCard = tester.getRect(
          find.byKey(const Key('mining-stellar-map-planet-homeworld')),
        );
        final lunarCard = tester.getRect(
          find.byKey(const Key('mining-stellar-map-planet-lunarFrontier')),
        );
        final activeTravel = find.byKey(
          const Key('mining-stellar-map-travel-homeworld'),
        );
        final lunarTravel = find.byKey(
          const Key('mining-stellar-map-travel-lunarFrontier'),
        );
        await tester.ensureVisible(lunarTravel);
        await tester.pump();

        // The unlocked non-current action pairs a readable label with the
        // cyan play-arrow hex instead of putting the label inside it.
        final label = find.descendant(
          of: lunarTravel,
          matching: find.text('TRAVEL'),
        );
        final hex = find.descendant(
          of: lunarTravel,
          matching: find.byType(MiningHex),
        );
        expect(label, findsOneWidget);
        expect(hex, findsOneWidget);
        final labelRect = tester.getRect(label);
        final hexRect = tester.getRect(hex);
        expect(labelRect.right, lessThanOrEqualTo(hexRect.left));
        expect(hexRect.contains(labelRect.center), isFalse);
        expect(
          find.descendant(of: hex, matching: find.byIcon(Icons.play_arrow)),
          findsOneWidget,
        );
        expect(tester.widget<MiningHex>(hex).fill, MiningTheme.highlight);
        expect(tester.getSize(lunarTravel).width, greaterThanOrEqualTo(48));
        expect(tester.getSize(lunarTravel).height, greaterThanOrEqualTo(48));
        expect(
          tester.getSize(lunarTravel).width,
          greaterThan(tester.getSize(activeTravel).width),
        );
        expect(
          tester.getRect(lunarTravel).right,
          greaterThan(lunarCard.right - 20),
        );

        // The current planet keeps its unchanged disabled hex and no label.
        expect(
          find.descendant(of: activeTravel, matching: find.text('TRAVEL')),
          findsNothing,
        );
        expect(
          tester
              .widget<MiningHex>(
                find.descendant(
                  of: activeTravel,
                  matching: find.byType(MiningHex),
                ),
              )
              .onTap,
          isNull,
        );
        expect(tester.getSize(activeTravel).width, 54);
        expect(
          tester.getRect(activeTravel).right,
          greaterThan(homeworldCard.right - 20),
        );

        // Locked planets keep their full-width unlock affordance.
        final marsUnlock = find.byKey(
          const Key('mining-stellar-map-unlock-marsFrontier'),
        );
        await tester.ensureVisible(marsUnlock);
        await tester.pump();
        expect(
          tester.getSize(marsUnlock).width,
          greaterThan(lunarCard.width - 40),
        );
        expect(tester.getSize(marsUnlock).height, greaterThanOrEqualTo(48));
        expect(
          find.descendant(of: marsUnlock, matching: find.text('TRAVEL')),
          findsNothing,
        );
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('travel controls route their planet and stay inert on current or '
      'busy cards', (tester) async {
    final view = StellarMapView.from(
      state: _stateWith(
        unlockedPlanets: {
          MiningPlanetId.homeworld,
          MiningPlanetId.lunarFrontier,
          MiningPlanetId.marsFrontier,
        },
      ),
      content: _content,
    );
    final traveled = <MiningPlanetId>[];
    await _pumpMap(
      tester,
      view: view,
      viewport: const Size(390, 844),
      onTravel: traveled.add,
    );
    final semantics = tester.ensureSemantics();

    final lunarTravel = find.byKey(
      const Key('mining-stellar-map-travel-lunarFrontier'),
    );
    await tester.ensureVisible(lunarTravel);
    await tester.pump();

    // The label and hex report through one enabled semantic button whose whole
    // row is the tap target; no inner label or hex node is announced.
    final lunarData = tester.getSemantics(lunarTravel).getSemanticsData();
    expect(lunarData.label, 'Travel to Lunar Frontier');
    expect(lunarData.flagsCollection.isButton, isTrue);
    expect(lunarData.flagsCollection.isEnabled, ui.Tristate.isTrue);
    expect(lunarData.hasAction(SemanticsAction.tap), isTrue);
    expect(lunarData.rect.width, greaterThanOrEqualTo(48));
    expect(lunarData.rect.height, greaterThanOrEqualTo(48));
    expect(find.bySemanticsLabel('Travel here'), findsNothing);
    expect(find.bySemanticsLabel('TRAVEL'), findsNothing);

    await tester.tap(
      find.descendant(of: lunarTravel, matching: find.text('TRAVEL')),
    );
    await tester.pump();
    expect(traveled, [MiningPlanetId.lunarFrontier]);
    await tester.tap(
      find.descendant(of: lunarTravel, matching: find.byType(MiningHex)),
    );
    await tester.pump();
    expect(traveled, [
      MiningPlanetId.lunarFrontier,
      MiningPlanetId.lunarFrontier,
    ]);
    tester.semantics.performAction(
      find.semantics.byLabel('Travel to Lunar Frontier'),
      SemanticsAction.tap,
    );
    await tester.pump();
    expect(traveled, [
      MiningPlanetId.lunarFrontier,
      MiningPlanetId.lunarFrontier,
      MiningPlanetId.lunarFrontier,
    ]);

    // The current planet keeps its disabled hex and never travels.
    final activeTravel = find.byKey(
      const Key('mining-stellar-map-travel-homeworld'),
    );
    await tester.ensureVisible(activeTravel);
    await tester.pump();
    expect(
      find.descendant(of: activeTravel, matching: find.text('TRAVEL')),
      findsNothing,
    );
    expect(
      tester
          .widget<MiningHex>(
            find.descendant(of: activeTravel, matching: find.byType(MiningHex)),
          )
          .semanticLabel,
      'Current location',
    );
    await tester.tap(activeTravel);
    await tester.pump();
    expect(traveled, hasLength(3));

    // A busy planet still shows the label and hex, but both are inert.
    final busyView = StellarMapView.from(
      state: _stateWith(
        unlockedPlanets: {
          MiningPlanetId.homeworld,
          MiningPlanetId.lunarFrontier,
        },
      ),
      content: _content,
      isBusy: true,
    );
    traveled.clear();
    await _pumpMap(
      tester,
      view: busyView,
      viewport: const Size(360, 640),
      onTravel: traveled.add,
    );
    final busyTravel = find.byKey(
      const Key('mining-stellar-map-travel-lunarFrontier'),
    );
    await tester.ensureVisible(busyTravel);
    await tester.pump();
    expect(
      find.descendant(of: busyTravel, matching: find.text('TRAVEL')),
      findsOneWidget,
    );
    final busyData = tester.getSemantics(busyTravel).getSemanticsData();
    expect(busyData.flagsCollection.isButton, isTrue);
    expect(busyData.flagsCollection.isEnabled, ui.Tristate.isFalse);
    expect(busyData.hasAction(SemanticsAction.tap), isFalse);
    await tester.tap(
      find.descendant(of: busyTravel, matching: find.text('TRAVEL')),
    );
    await tester.pump();
    await tester.tap(
      find.descendant(of: busyTravel, matching: find.byType(MiningHex)),
    );
    await tester.pump();
    expect(traveled, isEmpty);
    expect(tester.takeException(), isNull);
    semantics.dispose();
  });

  testWidgets(
    'travel control takes Tab focus and activates with Enter or Space',
    (tester) async {
      final view = StellarMapView.from(
        state: _stateWith(
          unlockedPlanets: {
            MiningPlanetId.homeworld,
            MiningPlanetId.lunarFrontier,
          },
        ),
        content: _content,
      );
      final traveled = <MiningPlanetId>[];
      await _pumpMap(
        tester,
        view: view,
        viewport: const Size(390, 844),
        onTravel: traveled.add,
      );

      final travel = find.byKey(
        const Key('mining-stellar-map-travel-lunarFrontier'),
      );
      await tester.ensureVisible(travel);
      await tester.pump();
      final focusNode = Focus.maybeOf(
        tester.element(
          find
              .descendant(of: travel, matching: find.byType(GestureDetector))
              .first,
        ),
      );
      expect(focusNode, isNotNull);
      expect(focusNode!.canRequestFocus, isTrue);

      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      expect(focusNode.hasFocus, isTrue);

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(traveled, [MiningPlanetId.lunarFrontier]);
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pump();
      expect(traveled, [
        MiningPlanetId.lunarFrontier,
        MiningPlanetId.lunarFrontier,
      ]);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('busy travel cannot take keyboard focus or activate', (
    tester,
  ) async {
    final view = StellarMapView.from(
      state: _stateWith(
        unlockedPlanets: {
          MiningPlanetId.homeworld,
          MiningPlanetId.lunarFrontier,
        },
      ),
      content: _content,
      isBusy: true,
    );
    final traveled = <MiningPlanetId>[];
    await _pumpMap(
      tester,
      view: view,
      viewport: const Size(390, 844),
      onTravel: traveled.add,
    );

    final travel = find.byKey(
      const Key('mining-stellar-map-travel-lunarFrontier'),
    );
    await tester.ensureVisible(travel);
    await tester.pump();
    final focusNode = Focus.maybeOf(
      tester.element(
        find
            .descendant(of: travel, matching: find.byType(GestureDetector))
            .first,
      ),
    );
    expect(focusNode, isNotNull);
    expect(focusNode!.canRequestFocus, isFalse);
    focusNode.requestFocus();
    await tester.pump();
    expect(focusNode.hasFocus, isFalse);

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pump();
    expect(traveled, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('874x402 landscape keeps the travel label beside its hex at text '
      'scale 1.3', (tester) async {
    final view = StellarMapView.from(
      state: _stateWith(
        unlockedPlanets: {
          MiningPlanetId.homeworld,
          MiningPlanetId.lunarFrontier,
        },
      ),
      content: _content,
    );
    final traveled = <MiningPlanetId>[];
    await _pumpMap(
      tester,
      view: view,
      viewport: const Size(874, 402),
      onTravel: traveled.add,
    );

    final travel = find.byKey(
      const Key('mining-stellar-map-travel-lunarFrontier'),
    );
    await tester.ensureVisible(travel);
    await tester.pump();
    final label = find.descendant(of: travel, matching: find.text('TRAVEL'));
    final hex = find.descendant(of: travel, matching: find.byType(MiningHex));
    expect(label, findsOneWidget);
    expect(hex, findsOneWidget);
    expect(
      tester.getRect(label).right,
      lessThanOrEqualTo(tester.getRect(hex).left),
    );
    expect(
      find.descendant(of: hex, matching: find.byIcon(Icons.play_arrow)),
      findsOneWidget,
    );
    expect(tester.getSize(travel).height, greaterThanOrEqualTo(48));
    final card = tester.getRect(
      find.byKey(const Key('mining-stellar-map-planet-lunarFrontier')),
    );
    expect(card.contains(tester.getRect(label).center), isTrue);
    expect(card.contains(tester.getRect(hex).center), isTrue);
    await tester.tap(label);
    await tester.pump();
    expect(traveled, [MiningPlanetId.lunarFrontier]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('fresh map teases Ceres behind Mars', (tester) async {
    final view = StellarMapView.from(
      state: MiningSave.initial(nowUtc: _start),
      content: _content,
    );
    await _pumpMap(tester, view: view);

    final ceres = find.byKey(
      const Key('mining-stellar-map-teaser-ceresFrontier'),
    );
    expect(ceres, findsOneWidget);
    expect(
      find.descendant(of: ceres, matching: find.text('UNLOCK MARS FIRST')),
      findsOneWidget,
    );
    expect(
      find.byKey(const Key('mining-stellar-map-planet-ceresFrontier')),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
  });

  for (final viewport in const [Size(360, 640), Size(430, 932)]) {
    testWidgets('Mars mastery shows a ready Ceres card with compact cash at '
        '${viewport.width.toInt()}x${viewport.height.toInt()}', (tester) async {
      final view = StellarMapView.from(
        state: _stateWith(
          cash: 30000000,
          technology: const TechnologyLevels(surveying: 5),
          unlockedPlanets: {
            MiningPlanetId.homeworld,
            MiningPlanetId.lunarFrontier,
            MiningPlanetId.marsFrontier,
          },
          activePlanet: MiningPlanetId.marsFrontier,
          sites: {
            for (final planet in const [
              MiningPlanetId.homeworld,
              MiningPlanetId.lunarFrontier,
              MiningPlanetId.marsFrontier,
            ])
              for (final site in _content.planet(planet).sites)
                site.id: _progress(
                  stage: MiningSiteStage.built,
                  commissioned: true,
                ),
          },
        ),
        content: _content,
      );
      MiningPlanetId? unlocked;
      await _pumpMap(
        tester,
        view: view,
        viewport: viewport,
        onUnlock: (id) => unlocked = id,
      );

      final ceres = find.byKey(
        const Key('mining-stellar-map-planet-ceresFrontier'),
      );
      expect(ceres, findsOneWidget);
      expect(
        find.descendant(of: ceres, matching: find.text('Ceres Frontier')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: ceres, matching: find.text('30.00M')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: ceres,
          matching: find.text('UNLOCK FOR 30.00M CASH'),
        ),
        findsOneWidget,
      );
      expect(find.textContaining('30000000'), findsNothing);
      expect(
        find.byKey(const Key('mining-stellar-map-teaser-ceresFrontier')),
        findsNothing,
      );
      expect(tester.takeException(), isNull);

      final unlock = find.byKey(
        const Key('mining-stellar-map-unlock-ceresFrontier'),
      );
      await tester.ensureVisible(unlock);
      await tester.pump();
      await tester.tap(unlock);
      expect(unlocked, MiningPlanetId.ceresFrontier);
    });
  }

  testWidgets('fresh map teases Io behind Ceres', (tester) async {
    final view = StellarMapView.from(
      state: MiningSave.initial(nowUtc: _start),
      content: _content,
    );
    await _pumpMap(tester, view: view);

    final io = find.byKey(const Key('mining-stellar-map-teaser-ioFrontier'));
    expect(io, findsOneWidget);
    expect(
      find.descendant(of: io, matching: find.text('UNLOCK CERES FIRST')),
      findsOneWidget,
    );
    expect(
      find.byKey(const Key('mining-stellar-map-planet-ioFrontier')),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
  });

  for (final viewport in const [Size(360, 640), Size(430, 932)]) {
    testWidgets('Ceres mastery shows a ready Io card with compact cash at '
        '${viewport.width.toInt()}x${viewport.height.toInt()}', (tester) async {
      final view = StellarMapView.from(
        state: _stateWith(
          cash: _content.planet(MiningPlanetId.ioFrontier).unlockCashCost,
          technology: const TechnologyLevels(surveying: 5),
          unlockedPlanets: {
            MiningPlanetId.homeworld,
            MiningPlanetId.lunarFrontier,
            MiningPlanetId.marsFrontier,
            MiningPlanetId.ceresFrontier,
          },
          activePlanet: MiningPlanetId.ceresFrontier,
          sites: {
            for (final planet in const [
              MiningPlanetId.homeworld,
              MiningPlanetId.lunarFrontier,
              MiningPlanetId.marsFrontier,
              MiningPlanetId.ceresFrontier,
            ])
              for (final site in _content.planet(planet).sites)
                site.id: _progress(
                  stage: MiningSiteStage.built,
                  commissioned: true,
                ),
          },
        ),
        content: _content,
      );
      MiningPlanetId? unlocked;
      await _pumpMap(
        tester,
        view: view,
        viewport: viewport,
        onUnlock: (id) => unlocked = id,
      );

      final io = find.byKey(const Key('mining-stellar-map-planet-ioFrontier'));
      expect(io, findsOneWidget);
      expect(
        find.descendant(of: io, matching: find.text('Io Frontier')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: io, matching: find.text('90.00M')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: io, matching: find.text('UNLOCK FOR 90.00M CASH')),
        findsOneWidget,
      );
      expect(find.textContaining('90000000'), findsNothing);
      expect(
        find.byKey(const Key('mining-stellar-map-teaser-ioFrontier')),
        findsNothing,
      );
      expect(tester.takeException(), isNull);

      final unlock = find.byKey(
        const Key('mining-stellar-map-unlock-ioFrontier'),
      );
      await tester.ensureVisible(unlock);
      await tester.pump();
      await tester.tap(unlock);
      expect(unlocked, MiningPlanetId.ioFrontier);
    });
  }

  testWidgets('critical map controls fit both phone sizes at text scale 1.3', (
    tester,
  ) async {
    final state = _stateWith(
      unlockedPlanets: {MiningPlanetId.homeworld, MiningPlanetId.lunarFrontier},
    );
    final view = StellarMapView.from(state: state, content: _content);
    for (final viewport in [const Size(360, 640), const Size(430, 932)]) {
      await _pumpMap(tester, view: view, viewport: viewport);
      expect(tester.takeException(), isNull);
      final navigation = find.byKey(const Key('mining-bottom-navigation'));
      expect(navigation, findsOneWidget);
      expect(
        tester.getRect(navigation).bottom,
        lessThanOrEqualTo(viewport.height),
      );
      for (final destination in MiningNavigationDestination.values) {
        final control = find.byKey(Key('mining-nav-${destination.name}'));
        expect(tester.getSize(control).height, greaterThanOrEqualTo(48));
        expect(tester.getSize(control).width, greaterThanOrEqualTo(48));
      }
      for (final planet in view.planets) {
        final card = find.byKey(
          Key('mining-stellar-map-planet-${planet.id.name}'),
        );
        expect(card, findsOneWidget);
        final indicators = find.byWidgetPredicate(
          (widget) =>
              widget.key is ValueKey<String> &&
              (widget.key! as ValueKey<String>).value.startsWith(
                'stellar-map-site-${planet.id.name}-',
              ),
        );
        expect(indicators, findsNWidgets(planet.isUnlocked ? 3 : 0));
      }
    }
  });

  testWidgets('site indicators never overlap the bottom planet action', (
    tester,
  ) async {
    // The active card and an unlocked non-active card both end their
    // indicator row above the 60px travel hex at bottom: 14. Assert
    // indicator.bottom <= action.top for every indicator on both cards.
    final view = StellarMapView.from(
      state: _stateWith(
        unlockedPlanets: {
          MiningPlanetId.homeworld,
          MiningPlanetId.lunarFrontier,
        },
      ),
      content: _content,
    );
    await _pumpMap(tester, view: view, viewport: const Size(430, 932));

    for (final planet in view.planets.where((planet) => planet.isUnlocked)) {
      final action = find.byKey(
        Key('mining-stellar-map-travel-${planet.id.name}'),
      );
      expect(action, findsOneWidget);
      final actionTop = tester.getRect(action).top;
      for (final site in _content.planet(planet.id).sites) {
        final indicator = find.byKey(
          Key('stellar-map-site-${planet.id.name}-${site.id.name}'),
        );
        expect(indicator, findsOneWidget);
        expect(
          tester.getRect(indicator).bottom,
          lessThanOrEqualTo(actionTop),
          reason:
              '${site.id.name} indicator overlaps the ${planet.id.name} '
              'action',
        );
      }
    }
  });

  testWidgets(
    'offsets landscape foreground controls by horizontal safe-area insets',
    (tester) async {
      // No orientation lock: rotating to landscape on a device with a
      // left/right display cutout must keep the cash chip, cargo gauge,
      // scroll content, and navigation out of the unsafe horizontal region
      // while the background stays full-bleed. Pump directly so the screen
      // reads MediaQuery.paddingOf(context) from the view padding.
      const padLeft = 44.0;
      const padRight = 44.0;
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(874, 402);
      tester.view.padding = const FakeViewPadding(
        left: padLeft,
        top: 0,
        right: padRight,
        bottom: 0,
      );
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        tester.view.resetPadding();
      });
      final view = StellarMapView.from(
        state: MiningSave.initial(nowUtc: _start),
        content: _content,
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(brightness: Brightness.dark, fontFamily: 'Orbitron'),
          home: StellarMapScreen(
            view: view,
            content: _content,
            onUnlock: (_) {},
            onTravel: (_) {},
            onRelaunch: () {},
            onDestinationSelected: (_) {},
          ),
        ),
      );
      await tester.pump();

      final cash = tester.getRect(find.byKey(const Key('mining-cash-chip')));
      final cargo = tester.getRect(find.byKey(const Key('mining-cargo-gauge')));
      final scroll = tester.getRect(
        find.byKey(const Key('stellar-map-scroll')),
      );
      final nav = tester.getRect(
        find.byKey(const Key('mining-bottom-navigation')),
      );
      expect(cash.left, padLeft);
      expect(cargo.right, 874 - 12 - padRight);
      expect(scroll.left, 14 + padLeft);
      expect(scroll.right, 874 - 14 - padRight);
      expect(nav.left, padLeft);
      expect(nav.right, 874 - padRight);
    },
  );

  testWidgets('fresh map shows no relaunch card or status line', (
    tester,
  ) async {
    final view = StellarMapView.from(
      state: MiningSave.initial(nowUtc: _start),
      content: _content,
    );
    await _pumpMap(tester, view: view, viewport: const Size(402, 874));

    expect(find.byKey(const Key('stellar-map-relaunch')), findsNothing);
    expect(find.byKey(const Key('stellar-map-relaunch-status')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('final-planet mastery shows an enabled relaunch card', (
    tester,
  ) async {
    final view = StellarMapView.from(state: _masteredSave(), content: _content);
    var relaunchCalls = 0;
    await _pumpMap(
      tester,
      view: view,
      viewport: const Size(402, 874),
      onRelaunch: () => relaunchCalls++,
    );

    final card = find.byKey(const Key('stellar-map-relaunch'));
    expect(card, findsOneWidget);
    final action = find.byKey(const Key('stellar-map-relaunch-action'));
    expect(tester.widget<ElevatedButton>(action).onPressed, isNotNull);
    await tester.ensureVisible(action);
    await tester.tap(action);
    expect(relaunchCalls, 1);
    expect(find.byKey(const Key('stellar-map-relaunch-status')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('busy map keeps the relaunch card with a disabled action', (
    tester,
  ) async {
    final view = StellarMapView.from(
      state: _masteredSave(),
      content: _content,
      isBusy: true,
    );
    await _pumpMap(tester, view: view, viewport: const Size(402, 874));

    expect(find.byKey(const Key('stellar-map-relaunch')), findsOneWidget);
    final action = find.byKey(const Key('stellar-map-relaunch-action'));
    expect(tester.widget<ElevatedButton>(action).onPressed, isNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('after a relaunch the status line leads the map scroll', (
    tester,
  ) async {
    final view = StellarMapView.from(
      state: MiningSave.initial(nowUtc: _start, relaunchCount: 1),
      content: _content,
    );
    await _pumpMap(tester, view: view, viewport: const Size(402, 874));

    final scroll = find.byKey(const Key('stellar-map-scroll'));
    final status = find.descendant(
      of: scroll,
      matching: find.text('RELAUNCH 1 · SALES ×1.5'),
    );
    expect(status, findsOneWidget);
    expect(
      tester.getRect(status).top,
      lessThan(
        tester
            .getRect(
              find.byKey(const Key('mining-stellar-map-planet-homeworld')),
            )
            .top,
      ),
    );
    expect(tester.takeException(), isNull);
  });

  for (final viewport in const [Size(360, 640), Size(430, 932)]) {
    testWidgets('mastered map with the relaunch card fits '
        '${viewport.width.toInt()}x${viewport.height.toInt()}', (tester) async {
      final view = StellarMapView.from(
        state: _masteredSave(),
        content: _content,
      );
      await _pumpMap(tester, view: view, viewport: viewport);

      expect(find.byKey(const Key('stellar-map-relaunch')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  group('planet names stay clear of the planet art', () {
    for (final viewport in const [Size(360, 640), Size(390, 844)]) {
      testWidgets('at ${viewport.width.toInt()}x${viewport.height.toInt()} '
          'text scale 1.3', (tester) async {
        final view = StellarMapView.from(
          state: _stateWith(
            // Every planet unlocked avoids the authored locked-card gate
            // column, which is not what this name/art regression measures.
            unlockedPlanets: {...MiningPlanetId.values},
          ),
          content: _content,
        );
        await _pumpMap(
          tester,
          view: view,
          viewport: viewport,
          bodyTextStyle: _productionBodyTextStyle,
        );

        for (final planet in const [
          MiningPlanetId.homeworld,
          MiningPlanetId.lunarFrontier,
          MiningPlanetId.marsFrontier,
          MiningPlanetId.ceresFrontier,
        ]) {
          await _expectNameClearOfArt(tester, planet);
        }
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('measures the inherited body style, not the theme style', (
      tester,
    ) async {
      // 1.5px tracking is six times the production 0.25px and visibly widens
      // the name beyond the theme's measured width.
      const inherited = TextStyle(
        fontFamily: 'Orbitron',
        fontSize: 14,
        letterSpacing: 1.5,
      );
      final view = StellarMapView.from(
        state: _stateWith(unlockedPlanets: {...MiningPlanetId.values}),
        content: _content,
      );
      await _pumpMap(tester, view: view, bodyTextStyle: inherited);

      for (final planet in const [
        MiningPlanetId.homeworld,
        MiningPlanetId.lunarFrontier,
      ]) {
        await _expectNameClearOfArt(tester, planet);
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'active long-named planet uses vertical clearance on narrow phones',
      (tester) async {
        final view = StellarMapView.from(
          state: _stateWith(
            unlockedPlanets: {...MiningPlanetId.values},
            activePlanet: MiningPlanetId.lunarFrontier,
          ),
          content: _content,
        );
        await _pumpMap(
          tester,
          view: view,
          viewport: const Size(360, 640),
          bodyTextStyle: _productionBodyTextStyle,
        );

        await _expectNameClearOfArt(
          tester,
          MiningPlanetId.lunarFrontier,
          isActive: true,
        );
        final card = tester.getRect(
          find.byKey(const Key('mining-stellar-map-planet-lunarFrontier')),
        );
        final art = tester.getRect(
          find.byKey(const Key('mining-stellar-map-planet-lunarFrontier-art')),
        );
        final chip = tester.getRect(
          find.descendant(
            of: find.byKey(
              const Key('mining-stellar-map-planet-lunarFrontier'),
            ),
            matching: find.text('ACTIVE'),
          ),
        );
        expect(art.height, greaterThanOrEqualTo(99));
        expect(art.bottom - card.top, greaterThanOrEqualTo(56));
        expect(chip.overlaps(art), isFalse);
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('locked planet requirements fit at text scale 1.3', () {
    final cases = <(MiningPlanetId, MiningSave)>[
      (MiningPlanetId.lunarFrontier, MiningSave.initial(nowUtc: _start)),
      (
        MiningPlanetId.ioFrontier,
        _stateWith(
          unlockedPlanets: {
            MiningPlanetId.homeworld,
            MiningPlanetId.lunarFrontier,
            MiningPlanetId.marsFrontier,
            MiningPlanetId.ceresFrontier,
          },
        ),
      ),
    ];

    for (final viewport in const [Size(360, 640), Size(402, 874)]) {
      for (final (id, state) in cases) {
        final name = _content.planet(id).name;
        testWidgets(
          '$name at ${viewport.width.toInt()}x${viewport.height.toInt()}',
          (tester) async {
            final semantics = tester.ensureSemantics();
            final view = StellarMapView.from(state: state, content: _content);
            await _pumpMap(
              tester,
              view: view,
              viewport: viewport,
              padding: const EdgeInsets.fromLTRB(0, 24, 0, 24),
              materialShell: true,
            );
            expect(
              tester.takeException(),
              isNull,
              reason: 'opening the map must not overflow',
            );

            final card = find.byKey(
              Key('mining-stellar-map-planet-${id.name}'),
            );
            await tester.ensureVisible(card);
            await tester.pump();
            expect(
              tester.takeException(),
              isNull,
              reason: '$name requirements overflow their fixed card',
            );

            final cardRect = tester.getRect(card);
            expect(cardRect.height, 191);
            expect(
              tester.getSemantics(card).label,
              startsWith('$name, locked planet'),
            );
            expect(
              find.ancestor(
                of: card,
                matching: find.byWidgetPredicate(
                  (widget) =>
                      widget is Semantics &&
                      widget.properties.label == '$name, locked planet',
                ),
              ),
              findsOneWidget,
            );

            final action = find.byKey(
              Key('mining-stellar-map-unlock-${id.name}'),
            );
            final actionRect = tester.getRect(action);
            expect(actionRect.height, 48);
            expect(cardRect.contains(actionRect.topLeft), isTrue);
            expect(
              cardRect.contains(actionRect.bottomRight - const Offset(1, 1)),
              isTrue,
            );

            final requirements = view.planet(id).requirements;
            expect(requirements, hasLength(3));
            for (final requirement in requirements) {
              final label =
                  '${requirement.label}, '
                  '${requirement.isSatisfied ? 'satisfied' : 'required'}';
              final row = find.descendant(
                of: card,
                matching: find.byWidgetPredicate(
                  (widget) =>
                      widget is Semantics && widget.properties.label == label,
                ),
              );
              expect(row, findsOneWidget);
              final rowRect = tester.getRect(row);
              expect(
                cardRect.contains(rowRect.topLeft),
                isTrue,
                reason: '$label is outside the card',
              );
              expect(
                cardRect.contains(rowRect.bottomRight - const Offset(1, 1)),
                isTrue,
                reason: '$label is clipped by the card',
              );
              expect(
                rowRect.bottom,
                lessThanOrEqualTo(actionRect.top),
                reason: '$label is hidden behind the unlock action',
              );

              final value = find.descendant(
                of: row,
                matching: find.byType(Text),
              );
              expect(value, findsOneWidget);
              final paragraph = tester.renderObject<RenderParagraph>(value);
              expect(
                paragraph.size.width,
                greaterThanOrEqualTo(
                  paragraph.getMaxIntrinsicWidth(double.infinity) - .5,
                ),
                reason: '$label value is wrapped or clipped',
              );
            }
            semantics.dispose();
          },
        );
      }
    }
  });
}
