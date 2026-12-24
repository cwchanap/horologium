import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:horologium/mining/mining_content.dart';
import 'package:horologium/mining/mining_state.dart';
import 'package:horologium/mining/presentation/mining_navigation.dart';
import 'package:horologium/mining/presentation/star_map_screen.dart';
import 'package:horologium/mining/star_map_view.dart';

import '../../support/mining_grid_fixtures.dart';
import '../../support/test_fonts.dart';

final _content = MiningContentRegistry.stellarMining();
final _start = DateTime.utc(2026, 8, 27, 12);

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
  MiningPlanetId? activePlanet,
  Map<MiningSiteId, SiteProgress>? sites,
  int relaunchCount = 0,
}) {
  var base = MiningSave.initial(nowUtc: _start, relaunchCount: relaunchCount);
  if (unlockedPlanets != null) {
    base = base.copyWith(unlockedPlanetIds: unlockedPlanets);
  }
  return base.copyWith(
    cash: cash,
    technology: technology,
    surveyedPlanetIds: surveyedPlanets,
    activePlanetId: activePlanet,
    sites: sites == null ? null : {...base.sites, ...sites},
  );
}

Map<MiningSiteId, SiteProgress> _commissioned(
  MiningPlanetId planetId, {
  int? only,
}) {
  final sites = _content.planet(planetId).sites;
  final count = only ?? sites.length;
  return {
    for (var index = 0; index < count; index++)
      sites[index].id: _progress(
        stage: MiningSiteStage.built,
        commissioned: true,
      ),
  };
}

MiningSave _allMastered({
  MiningPlanetId active = MiningPlanetId.ioFrontier,
  int cash = 214600000,
  int relaunchCount = 0,
}) => _stateWith(
  cash: cash,
  technology: const TechnologyLevels(surveying: 5),
  unlockedPlanets: MiningPlanetId.values.toSet(),
  activePlanet: active,
  sites: {for (final planet in MiningPlanetId.values) ..._commissioned(planet)},
  relaunchCount: relaunchCount,
);

MiningSave _lunarHeldMarsSurveyed({
  int cash = 8200000,
  int lunarCommissioned = 2,
  TechnologyLevels technology = const TechnologyLevels(surveying: 5),
  MiningPlanetId active = MiningPlanetId.lunarFrontier,
}) => _stateWith(
  cash: cash,
  technology: technology,
  unlockedPlanets: const {
    MiningPlanetId.homeworld,
    MiningPlanetId.lunarFrontier,
  },
  surveyedPlanets: const {MiningPlanetId.marsFrontier},
  activePlanet: active,
  sites: {
    ..._commissioned(MiningPlanetId.homeworld),
    ..._commissioned(MiningPlanetId.lunarFrontier, only: lunarCommissioned),
  },
);

Future<void> _pumpMap(
  WidgetTester tester, {
  required StarMapView view,
  ValueChanged<MiningPlanetId>? onSurvey,
  ValueChanged<MiningPlanetId>? onUnlock,
  ValueChanged<MiningPlanetId>? onTravel,
  VoidCallback? onRelaunch,
  ValueChanged<MiningNavigationDestination>? onDestinationSelected,
  Size viewport = const Size(390, 844),
  EdgeInsets padding = EdgeInsets.zero,
  double textScale = 1.0,
  bool? disableAnimations,
  int cash = 0,
  double cargo = 0,
  double capacity = 0,
  int projectedValue = 0,
  bool productionWrapper = false,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = viewport;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
  final screen = StarMapScreen(
    view: view,
    content: _content,
    cash: cash,
    cargo: cargo,
    capacity: capacity,
    projectedValue: projectedValue,
    onSurvey: onSurvey ?? (_) {},
    onUnlock: onUnlock ?? (_) {},
    onTravel: onTravel ?? (_) {},
    onRelaunch: onRelaunch ?? () {},
    onDestinationSelected: onDestinationSelected ?? (_) {},
  );
  final mediaQuery = MediaQuery(
    data: MediaQueryData(
      size: viewport,
      padding: padding,
      textScaler: TextScaler.linear(textScale),
      disableAnimations: disableAnimations ?? false,
    ),
    child: screen,
  );
  await tester.pumpWidget(
    MaterialApp(
      key: const Key('star-map-test-app'),
      theme: ThemeData(brightness: Brightness.dark, fontFamily: 'Orbitron'),
      home: productionWrapper
          ? Scaffold(
              backgroundColor: const Color(0xFF07111E),
              body: Stack(
                children: [
                  Positioned.fill(
                    child: Listener(
                      behavior: HitTestBehavior.opaque,
                      onPointerDown: (_) {},
                      child: mediaQuery,
                    ),
                  ),
                ],
              ),
            )
          : mediaQuery,
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 100));
}

String _screenSnapshot(WidgetTester tester) {
  final items = <String>[];
  for (final element in tester.allElements) {
    final widget = element.widget;
    final key = widget.key;
    if (key is ValueKey<String>) {
      final render = element.renderObject;
      if (render is RenderBox && render.hasSize) {
        final origin = render.localToGlobal(Offset.zero);
        items.add(
          '$key ${widget.runtimeType} '
          '${origin.dx.toStringAsFixed(3)},${origin.dy.toStringAsFixed(3)} '
          '${render.size.width.toStringAsFixed(3)}x'
          '${render.size.height.toStringAsFixed(3)}',
        );
      } else {
        items.add('$key ${widget.runtimeType}');
      }
    } else if (widget is Text) {
      items.add('Text:${widget.data}:${widget.style?.color}');
    } else if (widget is Icon) {
      items.add('Icon:${widget.icon?.codePoint}:${widget.color}');
    }
  }
  final semantics = tester.ensureSemantics();
  items.add(tester.getSemantics(find.byType(StarMapScreen)).toStringDeep());
  semantics.dispose();
  return items.join('\n');
}

Rect _rect(WidgetTester tester, String key) =>
    tester.getRect(find.byKey(Key(key)));

String _nodeKey(MiningPlanetId id) => 'star-map-node-${id.name}';
String _nameKey(MiningPlanetId id) => 'star-map-name-${id.name}';
String _pipsKey(MiningPlanetId id) => 'star-map-pips-${id.name}';

void _expectNoOverlap(Rect first, Rect second, String reason) {
  expect(first.overlaps(second), isFalse, reason: '$reason: $first vs $second');
}

Future<void> _expectLandscapeClear(WidgetTester tester, Size viewport) async {
  final scrollFinder = find.byKey(const Key('star-map-scroll'));
  final scroll = tester.getRect(scrollFinder);
  final chrome = <String, Rect>{
    'relaunch': _rect(tester, 'star-map-relaunch'),
    'cash': _rect(tester, 'mining-cash-chip'),
    'cargo': _rect(tester, 'mining-cargo-gauge'),
    'title': _rect(tester, 'star-map-title'),
    'sheet': _rect(tester, 'star-map-sheet'),
    'nav': _rect(tester, 'mining-bottom-navigation'),
  };
  final chromeEntries = chrome.entries.toList();
  for (var i = 0; i < chromeEntries.length; i++) {
    for (var j = i + 1; j < chromeEntries.length; j++) {
      _expectNoOverlap(
        chromeEntries[i].value,
        chromeEntries[j].value,
        '${chromeEntries[i].key} vs ${chromeEntries[j].key}',
      );
    }
  }
  final screen = Offset.zero & viewport;
  for (final entry in chrome.entries) {
    final rect = entry.value;
    expect(
      rect.left,
      greaterThanOrEqualTo(screen.left - .5),
      reason: '${entry.key} leaves the left edge',
    );
    expect(
      rect.right,
      lessThanOrEqualTo(screen.right + .5),
      reason: '${entry.key} leaves the right edge',
    );
    expect(
      rect.top,
      greaterThanOrEqualTo(screen.top - .5),
      reason: '${entry.key} leaves the top edge',
    );
    expect(
      rect.bottom,
      lessThanOrEqualTo(screen.bottom + .5),
      reason: '${entry.key} leaves the bottom edge',
    );
    _expectNoOverlap(scroll, rect, 'canvas viewport vs ${entry.key}');
  }
  final io = MiningPlanetId.ioFrontier;
  final ioRects = <String, Rect>{
    'node': tester.getRect(find.byKey(Key(_nodeKey(io)))),
    'pin': tester.getRect(find.byKey(const Key('star-map-pin-ioFrontier'))),
    'name': tester.getRect(find.byKey(Key(_nameKey(io)))),
    'pips': tester.getRect(find.byKey(Key(_pipsKey(io)))),
  };
  for (final entry in ioRects.entries) {
    final rect = entry.value;
    expect(rect.left, greaterThanOrEqualTo(scroll.left - .5));
    expect(rect.right, lessThanOrEqualTo(scroll.right + .5));
    expect(rect.top, greaterThanOrEqualTo(scroll.top - .5));
    expect(rect.bottom, lessThanOrEqualTo(scroll.bottom + .5));
    for (final chromeEntry in chrome.entries) {
      _expectNoOverlap(
        rect,
        chromeEntry.value,
        'Io ${entry.key} vs ${chromeEntry.key}',
      );
    }
  }
  final bodyFinders = <String, Finder>{};
  for (final id in MiningPlanetId.values) {
    for (final key in [
      _nodeKey(id),
      _nameKey(id),
      _pipsKey(id),
      if (id == io) 'star-map-pin-${id.name}',
    ]) {
      final finder = find.byKey(Key(key));
      expect(finder, findsOneWidget, reason: '$key should be present');
      bodyFinders[key] = finder;
    }
  }
  final checked = <String>{};
  void checkVisible() {
    for (final entry in bodyFinders.entries) {
      final visible = tester.getRect(entry.value).intersect(scroll);
      if (visible.width <= 0 || visible.height <= 0) continue;
      checked.add(entry.key);
      for (final chromeEntry in chrome.entries) {
        _expectNoOverlap(
          visible,
          chromeEntry.value,
          '${entry.key} visible vs ${chromeEntry.key}',
        );
      }
    }
  }

  checkVisible();
  final position = tester
      .state<ScrollableState>(
        find.descendant(of: scrollFinder, matching: find.byType(Scrollable)),
      )
      .position;
  if (position.maxScrollExtent > 0) {
    position.jumpTo(position.maxScrollExtent);
    await tester.pump();
    final bottomScroll = tester.getRect(scrollFinder);
    expect(bottomScroll, scroll);
    expect(_rect(tester, 'star-map-sheet'), chrome['sheet']);
    expect(_rect(tester, 'mining-bottom-navigation'), chrome['nav']);
    checkVisible();
    position.jumpTo(0);
    await tester.pump();
  }
  expect(
    checked,
    containsAll(bodyFinders.keys),
    reason: 'every body node, name, pips and pin must be checked when visible',
  );
}

FocusNode _buttonFocusNode(WidgetTester tester, Finder button) {
  final gesture = find.descendant(
    of: button,
    matching: find.byType(GestureDetector),
  );
  expect(gesture, findsOneWidget);
  final node = Focus.maybeOf(tester.element(gesture));
  expect(node, isNotNull);
  return node!;
}

Future<void> _tabToFocus(
  WidgetTester tester,
  FocusNode node, {
  int maxTabs = 20,
}) async {
  expect(node.canRequestFocus, isTrue);
  var focused = false;
  for (var tab = 0; tab < maxTabs && !focused; tab++) {
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    focused = node.hasFocus;
  }
  expect(focused, isTrue, reason: 'Tab traversal must reach the action');
}

Future<void> _expectDisabledAction(
  WidgetTester tester,
  Finder button, {
  required void Function() expectNoAction,
}) async {
  final node = _buttonFocusNode(tester, button);
  expect(node.canRequestFocus, isFalse);
  node.requestFocus();
  await tester.pump();
  expect(node.hasFocus, isFalse);
  await tester.sendKeyEvent(LogicalKeyboardKey.enter);
  await tester.pump();
  await tester.sendKeyEvent(LogicalKeyboardKey.space);
  await tester.pump();
  expectNoAction();
}

void main() {
  setUpAll(loadProductionTestFonts);
  tearDownAll(restoreProductionFontsInWebTests);

  group('StarMapScreen actions and state', () {
    testWidgets('fresh map exposes every node, the active marker and the '
        'detected survey', (tester) async {
      final semantics = tester.ensureSemantics();
      final surveyed = <MiningPlanetId>[];
      await _pumpMap(
        tester,
        view: StarMapView.from(
          state: _stateWith(cash: 20000),
          content: _content,
        ),
        onSurvey: surveyed.add,
      );

      expect(find.byKey(const Key('star-map-screen')), findsOneWidget);
      for (final id in MiningPlanetId.values) {
        expect(find.byKey(Key(_nodeKey(id))), findsOneWidget);
        final size = tester.getSize(find.byKey(Key(_nodeKey(id))));
        expect(size.width, greaterThanOrEqualTo(44), reason: id.name);
        expect(size.height, greaterThanOrEqualTo(44), reason: id.name);
      }
      expect(
        tester
            .getSemantics(find.byKey(Key(_nodeKey(MiningPlanetId.homeworld))))
            .label,
        'Homeworld, reached, 0 of 3 sites commissioned, you are here',
      );
      expect(
        tester
            .getSemantics(
              find.byKey(Key(_nodeKey(MiningPlanetId.lunarFrontier))),
            )
            .label,
        'Lunar Frontier, detected',
      );
      for (final id in const [
        MiningPlanetId.marsFrontier,
        MiningPlanetId.ceresFrontier,
        MiningPlanetId.ioFrontier,
      ]) {
        final node = tester.getSemantics(find.byKey(Key(_nodeKey(id))));
        expect(node.label, 'Unknown body');
        final data = node.getSemanticsData();
        expect(data.flagsCollection.isButton, isTrue);
        expect(data.flagsCollection.isEnabled, ui.Tristate.isFalse);
        expect(data.hasAction(SemanticsAction.tap), isFalse);
        expect(find.byKey(Key(_nameKey(id))), findsNothing);
      }
      expect(find.byKey(const Key('star-map-pin-homeworld')), findsOneWidget);

      final sheetTitle = tester
          .widget<Text>(find.byKey(const Key('star-map-sheet-title')))
          .data;
      expect(sheetTitle, 'Lunar Frontier');
      expect(
        find.byKey(const Key('star-map-placeholder-lunarFrontier-0')),
        findsOneWidget,
      );
      expect(find.text('10K'), findsOneWidget);
      final survey = find.byKey(
        const Key('mining-star-map-survey-lunarFrontier'),
      );
      expect(
        tester.getSemantics(survey).label,
        'Survey Lunar Frontier for 10,000 cash',
      );
      await tester.tap(survey);
      await tester.pump();
      expect(surveyed, [MiningPlanetId.lunarFrontier]);
      semantics.dispose();
    });

    testWidgets('fresh balance disabled survey announces its action, price '
        'and blocked reason', (tester) async {
      final semantics = tester.ensureSemantics();
      final surveyed = <MiningPlanetId>[];
      await _pumpMap(
        tester,
        view: StarMapView.from(
          state: MiningSave.initial(nowUtc: _start),
          content: _content,
        ),
        onSurvey: surveyed.add,
      );
      final survey = find.byKey(
        const Key('mining-star-map-survey-lunarFrontier'),
      );
      final node = tester.getSemantics(survey);
      expect(
        node.label,
        'Survey Lunar Frontier for 10,000 cash. Not enough cash.',
      );
      expect(
        node.getSemanticsData().flagsCollection.isEnabled,
        ui.Tristate.isFalse,
      );
      final tooltip = tester.widget<Tooltip>(
        find.ancestor(of: survey, matching: find.byType(Tooltip)),
      );
      expect(
        tooltip.message,
        'Survey Lunar Frontier for 10,000 cash. Not enough cash.',
      );
      expect(find.text('10K'), findsOneWidget);
      await tester.tap(survey);
      await tester.pump();
      expect(surveyed, isEmpty);
      expect(tester.takeException(), isNull);
      semantics.dispose();
    });

    testWidgets('blocked survey announces an exact million-plus price', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await _pumpMap(
        tester,
        view: StarMapView.from(
          state: _stateWith(
            cash: 0,
            unlockedPlanets: const {
              MiningPlanetId.homeworld,
              MiningPlanetId.lunarFrontier,
              MiningPlanetId.marsFrontier,
            },
            activePlanet: MiningPlanetId.marsFrontier,
            sites: {
              ..._commissioned(MiningPlanetId.homeworld),
              ..._commissioned(MiningPlanetId.lunarFrontier),
              ..._commissioned(MiningPlanetId.marsFrontier),
            },
          ),
          content: _content,
        ),
      );
      expect(
        tester.widget<Text>(find.byKey(const Key('star-map-sheet-title'))).data,
        'Ceres Frontier',
      );
      final survey = find.byKey(
        const Key('mining-star-map-survey-ceresFrontier'),
      );
      expect(
        tester.getSemantics(survey).label,
        'Survey Ceres Frontier for 1,500,000 cash. Not enough cash.',
      );
      final tooltip = tester.widget<Tooltip>(
        find.ancestor(of: survey, matching: find.byType(Tooltip)),
      );
      expect(
        tooltip.message,
        'Survey Ceres Frontier for 1,500,000 cash. Not enough cash.',
      );
      expect(find.text('1.50M'), findsOneWidget);
      expect(tester.takeException(), isNull);
      semantics.dispose();
    });

    testWidgets('node taps select the body without moving nodes or calling '
        'actions', (tester) async {
      final traveled = <MiningPlanetId>[];
      final unlocked = <MiningPlanetId>[];
      final surveyed = <MiningPlanetId>[];
      await _pumpMap(
        tester,
        view: StarMapView.from(
          state: _stateWith(cash: 20000),
          content: _content,
        ),
        onSurvey: surveyed.add,
        onUnlock: unlocked.add,
        onTravel: traveled.add,
      );
      final before = {
        for (final id in MiningPlanetId.values)
          id: tester.getRect(find.byKey(Key(_nodeKey(id)))),
      };
      expect(
        tester.widget<Text>(find.byKey(const Key('star-map-sheet-title'))).data,
        'Lunar Frontier',
      );

      await tester.tap(find.byKey(Key(_nodeKey(MiningPlanetId.homeworld))));
      await tester.pump();
      expect(
        tester.widget<Text>(find.byKey(const Key('star-map-sheet-title'))).data,
        'Homeworld',
      );
      expect(surveyed, isEmpty);
      expect(unlocked, isEmpty);
      expect(traveled, isEmpty);

      await tester.tap(find.byKey(Key(_nodeKey(MiningPlanetId.lunarFrontier))));
      await tester.pump();
      expect(
        tester.widget<Text>(find.byKey(const Key('star-map-sheet-title'))).data,
        'Lunar Frontier',
      );
      for (final id in MiningPlanetId.values) {
        expect(
          tester.getRect(find.byKey(Key(_nodeKey(id)))),
          before[id],
          reason: '${id.name} moved on selection',
        );
      }
    });

    testWidgets('unlock and travel forward through the sheet buttons', (
      tester,
    ) async {
      final unlocked = <MiningPlanetId>[];
      final traveled = <MiningPlanetId>[];
      final state = _stateWith(
        cash: 9500000,
        technology: const TechnologyLevels(surveying: 5),
        unlockedPlanets: const {
          MiningPlanetId.homeworld,
          MiningPlanetId.lunarFrontier,
        },
        surveyedPlanets: const {MiningPlanetId.marsFrontier},
        activePlanet: MiningPlanetId.lunarFrontier,
        sites: {
          ..._commissioned(MiningPlanetId.homeworld),
          ..._commissioned(MiningPlanetId.lunarFrontier),
        },
      );
      await _pumpMap(
        tester,
        view: StarMapView.from(state: state, content: _content),
        onUnlock: unlocked.add,
        onTravel: traveled.add,
      );
      expect(
        tester.widget<Text>(find.byKey(const Key('star-map-sheet-title'))).data,
        'Mars Frontier',
      );
      final unlock = find.byKey(
        const Key('mining-star-map-unlock-marsFrontier'),
      );
      expect(unlock, findsOneWidget);
      await tester.tap(unlock);
      await tester.pump();
      expect(unlocked, [MiningPlanetId.marsFrontier]);
      expect(traveled, isEmpty);

      await tester.tap(find.byKey(Key(_nodeKey(MiningPlanetId.homeworld))));
      await tester.pump();
      final travel = find.byKey(const Key('mining-star-map-travel-homeworld'));
      expect(travel, findsOneWidget);
      await tester.tap(travel);
      await tester.pump();
      expect(traveled, [MiningPlanetId.homeworld]);
    });

    testWidgets('active body shows the pin and here marker, not travel', (
      tester,
    ) async {
      final traveled = <MiningPlanetId>[];
      final semantics = tester.ensureSemantics();
      await _pumpMap(
        tester,
        view: StarMapView.from(state: _allMastered(), content: _content),
        onTravel: traveled.add,
      );
      expect(find.byKey(const Key('star-map-pin-ioFrontier')), findsOneWidget);
      expect(
        find.byKey(const Key('mining-star-map-here-ioFrontier')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('mining-star-map-travel-ioFrontier')),
        findsNothing,
      );
      expect(
        tester
            .getSemantics(find.byKey(Key(_nodeKey(MiningPlanetId.ioFrontier))))
            .label,
        'Io Frontier, reached, 3 of 3 sites commissioned, you are here',
      );
      expect(
        tester
            .getSemantics(find.byKey(Key(_nodeKey(MiningPlanetId.homeworld))))
            .label,
        'Homeworld, reached, 3 of 3 sites commissioned',
      );

      await tester.tap(find.byKey(Key(_nodeKey(MiningPlanetId.homeworld))));
      await tester.pump();
      final travel = find.byKey(const Key('mining-star-map-travel-homeworld'));
      expect(travel, findsOneWidget);
      await tester.tap(travel);
      await tester.pump();
      expect(traveled, [MiningPlanetId.homeworld]);
      expect(tester.takeException(), isNull);
      semantics.dispose();
    });

    testWidgets('busy disables survey, unlock, travel and relaunch actions', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      final surveys = <MiningPlanetId>[];
      final unlocks = <MiningPlanetId>[];
      final travels = <MiningPlanetId>[];
      var relaunches = 0;

      await _pumpMap(
        tester,
        view: StarMapView.from(
          state: _stateWith(cash: 20000),
          content: _content,
          isBusy: true,
        ),
        onSurvey: surveys.add,
      );
      final survey = find.byKey(
        const Key('mining-star-map-survey-lunarFrontier'),
      );
      expect(tester.getSemantics(survey).label, 'Finishing previous action…');
      expect(
        tester
            .getSemantics(survey)
            .getSemanticsData()
            .flagsCollection
            .isEnabled,
        ui.Tristate.isFalse,
      );
      await tester.tap(survey);
      await tester.pump();
      expect(surveys, isEmpty);

      await _pumpMap(
        tester,
        view: StarMapView.from(
          state: _lunarHeldMarsSurveyed(cash: 9500000, lunarCommissioned: 3),
          content: _content,
          isBusy: true,
        ),
        onUnlock: unlocks.add,
      );
      final unlock = find.byKey(
        const Key('mining-star-map-unlock-marsFrontier'),
      );
      expect(tester.getSemantics(unlock).label, 'Finishing previous action…');
      expect(
        tester
            .getSemantics(unlock)
            .getSemanticsData()
            .flagsCollection
            .isEnabled,
        ui.Tristate.isFalse,
      );
      await tester.tap(unlock);
      await tester.pump();
      expect(unlocks, isEmpty);

      await _pumpMap(
        tester,
        view: StarMapView.from(
          state: _allMastered(active: MiningPlanetId.ioFrontier),
          content: _content,
          isBusy: true,
        ),
        onTravel: travels.add,
        onRelaunch: () => relaunches++,
      );
      await tester.tap(find.byKey(Key(_nodeKey(MiningPlanetId.homeworld))));
      await tester.pump();
      final travel = find.byKey(const Key('mining-star-map-travel-homeworld'));
      expect(travel, findsOneWidget);
      expect(tester.getSemantics(travel).label, 'Finishing previous action…');
      await tester.tap(travel);
      await tester.pump();
      expect(travels, isEmpty);
      final relaunch = find.byKey(const Key('star-map-relaunch-action'));
      expect(
        tester
            .getSemantics(relaunch)
            .getSemanticsData()
            .flagsCollection
            .isEnabled,
        ui.Tristate.isFalse,
      );
      await tester.tap(relaunch);
      await tester.pump();
      expect(relaunches, 0);
      expect(tester.takeException(), isNull);
      semantics.dispose();
    });

    testWidgets('busy copy takes priority over a blocked reason', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await _pumpMap(
        tester,
        view: StarMapView.from(
          state: MiningSave.initial(nowUtc: _start),
          content: _content,
          isBusy: true,
        ),
      );
      final survey = find.byKey(
        const Key('mining-star-map-survey-lunarFrontier'),
      );
      expect(tester.getSemantics(survey).label, 'Finishing previous action…');

      await _pumpMap(
        tester,
        view: StarMapView.from(
          state: _lunarHeldMarsSurveyed(cash: 9500000, lunarCommissioned: 1),
          content: _content,
          isBusy: true,
        ),
      );
      final unlock = find.byKey(
        const Key('mining-star-map-unlock-marsFrontier'),
      );
      expect(tester.getSemantics(unlock).label, 'Finishing previous action…');
      expect(tester.takeException(), isNull);
      semantics.dispose();
    });

    testWidgets('relaunch pill appears only after final mastery and carries '
        'the next multiplier', (tester) async {
      var relaunches = 0;
      final fresh = StarMapView.from(
        state: MiningSave.initial(nowUtc: _start),
        content: _content,
      );
      await _pumpMap(tester, view: fresh, onRelaunch: () => relaunches++);
      expect(find.byKey(const Key('star-map-relaunch')), findsNothing);
      expect(find.byKey(const Key('star-map-relaunch-status')), findsNothing);

      await _pumpMap(
        tester,
        view: StarMapView.from(
          state: _allMastered(relaunchCount: 1),
          content: _content,
        ),
        onRelaunch: () => relaunches++,
      );
      expect(find.byKey(const Key('star-map-relaunch')), findsOneWidget);
      expect(
        tester
            .widget<Text>(
              find.descendant(
                of: find.byKey(const Key('star-map-relaunch')),
                matching: find.text('×2'),
              ),
            )
            .data,
        '×2',
      );
      expect(
        tester.widget<Text>(find.byKey(const Key('star-map-multiplier'))).data,
        '×1.5',
      );
      await tester.tap(find.byKey(const Key('star-map-relaunch-action')));
      await tester.pump();
      expect(relaunches, 1);
      expect(tester.takeException(), isNull);
    });
  });

  group('StarMapScreen keyboard', () {
    testWidgets('known node takes Tab focus and selects with Enter or Space', (
      tester,
    ) async {
      await _pumpMap(
        tester,
        view: StarMapView.from(
          state: _stateWith(cash: 20000),
          content: _content,
        ),
      );
      expect(
        tester.widget<Text>(find.byKey(const Key('star-map-sheet-title'))).data,
        'Lunar Frontier',
      );

      final homeworld = find.byKey(Key(_nodeKey(MiningPlanetId.homeworld)));
      final homeworldFocus = _buttonFocusNode(tester, homeworld);
      expect(homeworldFocus.canRequestFocus, isTrue);
      await _tabToFocus(tester, homeworldFocus, maxTabs: 4);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(
        tester.widget<Text>(find.byKey(const Key('star-map-sheet-title'))).data,
        'Homeworld',
      );

      final lunar = find.byKey(Key(_nodeKey(MiningPlanetId.lunarFrontier)));
      await _tabToFocus(tester, _buttonFocusNode(tester, lunar), maxTabs: 8);
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pump();
      expect(
        tester.widget<Text>(find.byKey(const Key('star-map-sheet-title'))).data,
        'Lunar Frontier',
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('survey takes Tab focus and activates with Enter or Space', (
      tester,
    ) async {
      final surveyed = <MiningPlanetId>[];
      await _pumpMap(
        tester,
        view: StarMapView.from(
          state: _stateWith(cash: 20000),
          content: _content,
        ),
        onSurvey: surveyed.add,
      );
      final survey = find.byKey(
        const Key('mining-star-map-survey-lunarFrontier'),
      );
      final focus = _buttonFocusNode(tester, survey);
      expect(focus.canRequestFocus, isTrue);
      await _tabToFocus(tester, focus, maxTabs: 8);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(surveyed, [MiningPlanetId.lunarFrontier]);
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pump();
      expect(surveyed, [
        MiningPlanetId.lunarFrontier,
        MiningPlanetId.lunarFrontier,
      ]);
      expect(tester.takeException(), isNull);
    });

    testWidgets('unlock takes Tab focus and activates with Enter or Space', (
      tester,
    ) async {
      final unlocked = <MiningPlanetId>[];
      await _pumpMap(
        tester,
        view: StarMapView.from(
          state: _lunarHeldMarsSurveyed(cash: 9500000, lunarCommissioned: 3),
          content: _content,
        ),
        onUnlock: unlocked.add,
      );
      final unlock = find.byKey(
        const Key('mining-star-map-unlock-marsFrontier'),
      );
      final focus = _buttonFocusNode(tester, unlock);
      expect(focus.canRequestFocus, isTrue);
      await _tabToFocus(tester, focus, maxTabs: 12);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(unlocked, [MiningPlanetId.marsFrontier]);
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pump();
      expect(unlocked, [
        MiningPlanetId.marsFrontier,
        MiningPlanetId.marsFrontier,
      ]);
      expect(tester.takeException(), isNull);
    });

    testWidgets('travel takes Tab focus and activates with Enter or Space', (
      tester,
    ) async {
      final traveled = <MiningPlanetId>[];
      await _pumpMap(
        tester,
        view: StarMapView.from(state: _allMastered(), content: _content),
        onTravel: traveled.add,
      );
      await tester.tap(find.byKey(Key(_nodeKey(MiningPlanetId.homeworld))));
      await tester.pump();
      final travel = find.byKey(const Key('mining-star-map-travel-homeworld'));
      final focus = _buttonFocusNode(tester, travel);
      expect(focus.canRequestFocus, isTrue);
      await _tabToFocus(tester, focus, maxTabs: 12);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(traveled, [MiningPlanetId.homeworld]);
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pump();
      expect(traveled, [MiningPlanetId.homeworld, MiningPlanetId.homeworld]);
      expect(tester.takeException(), isNull);
    });

    testWidgets('relaunch takes Tab focus and activates with Enter or Space', (
      tester,
    ) async {
      var relaunches = 0;
      await _pumpMap(
        tester,
        view: StarMapView.from(
          state: _allMastered(relaunchCount: 0),
          content: _content,
        ),
        onRelaunch: () => relaunches++,
      );
      final relaunch = find.byKey(const Key('star-map-relaunch-action'));
      final focus = _buttonFocusNode(tester, relaunch);
      expect(focus.canRequestFocus, isTrue);
      await _tabToFocus(tester, focus, maxTabs: 12);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(relaunches, 1);
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pump();
      expect(relaunches, 2);
      expect(tester.takeException(), isNull);
    });

    testWidgets('mobile Page Down works with bottom navigation focused', (
      tester,
    ) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      try {
        await _pumpMap(
          tester,
          view: StarMapView.from(
            state: _lunarHeldMarsSurveyed(cash: 9500000),
            content: _content,
          ),
        );
        final nav = find.byKey(const Key('mining-nav-siteDeck'));
        final navFocus = Focus.maybeOf(tester.element(nav));
        expect(navFocus, isNotNull);
        navFocus!.requestFocus();
        await tester.pump();
        expect(navFocus.hasFocus, isTrue);
        await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
        await tester.pump();
        expect(tester.takeException(), isNull);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });

    testWidgets('busy actions cannot take keyboard focus or activate', (
      tester,
    ) async {
      final surveys = <MiningPlanetId>[];
      final unlocks = <MiningPlanetId>[];
      final travels = <MiningPlanetId>[];
      var relaunches = 0;

      await _pumpMap(
        tester,
        view: StarMapView.from(
          state: _stateWith(cash: 20000),
          content: _content,
          isBusy: true,
        ),
        onSurvey: surveys.add,
      );
      await _expectDisabledAction(
        tester,
        find.byKey(const Key('mining-star-map-survey-lunarFrontier')),
        expectNoAction: () => expect(surveys, isEmpty),
      );

      await _pumpMap(
        tester,
        view: StarMapView.from(
          state: _lunarHeldMarsSurveyed(cash: 9500000, lunarCommissioned: 3),
          content: _content,
          isBusy: true,
        ),
        onUnlock: unlocks.add,
      );
      await _expectDisabledAction(
        tester,
        find.byKey(const Key('mining-star-map-unlock-marsFrontier')),
        expectNoAction: () => expect(unlocks, isEmpty),
      );

      await _pumpMap(
        tester,
        view: StarMapView.from(
          state: _allMastered(),
          content: _content,
          isBusy: true,
        ),
        onTravel: travels.add,
        onRelaunch: () => relaunches++,
      );
      await tester.tap(find.byKey(Key(_nodeKey(MiningPlanetId.homeworld))));
      await tester.pump();
      await _expectDisabledAction(
        tester,
        find.byKey(const Key('mining-star-map-travel-homeworld')),
        expectNoAction: () => expect(travels, isEmpty),
      );
      await _expectDisabledAction(
        tester,
        find.byKey(const Key('star-map-relaunch-action')),
        expectNoAction: () => expect(relaunches, 0),
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('blocked actions and unknown nodes cannot take keyboard focus '
        'or activate', (tester) async {
      final surveys = <MiningPlanetId>[];
      final unlocks = <MiningPlanetId>[];

      await _pumpMap(
        tester,
        view: StarMapView.from(state: _stateWith(cash: 0), content: _content),
        onSurvey: surveys.add,
      );
      await _expectDisabledAction(
        tester,
        find.byKey(const Key('mining-star-map-survey-lunarFrontier')),
        expectNoAction: () => expect(surveys, isEmpty),
      );

      await _pumpMap(
        tester,
        view: StarMapView.from(
          state: _lunarHeldMarsSurveyed(cash: 9499999, lunarCommissioned: 3),
          content: _content,
        ),
        onUnlock: unlocks.add,
      );
      await _expectDisabledAction(
        tester,
        find.byKey(const Key('mining-star-map-unlock-marsFrontier')),
        expectNoAction: () => expect(unlocks, isEmpty),
      );

      await _pumpMap(
        tester,
        view: StarMapView.from(
          state: _stateWith(cash: 20000),
          content: _content,
        ),
      );
      final unknown = find.byKey(Key(_nodeKey(MiningPlanetId.marsFrontier)));
      expect(
        find.descendant(of: unknown, matching: find.byType(Focus)),
        findsNothing,
      );
      expect(
        find.descendant(of: unknown, matching: find.byType(InkWell)),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    });
  });

  group('StarMapScreen selection and requirements', () {
    testWidgets('selection falls back to the suggestion when its body becomes '
        'unknown', (tester) async {
      await _pumpMap(
        tester,
        view: StarMapView.from(
          state: _lunarHeldMarsSurveyed(),
          content: _content,
        ),
      );
      expect(
        tester.widget<Text>(find.byKey(const Key('star-map-sheet-title'))).data,
        'Mars Frontier',
      );
      await tester.tap(find.byKey(Key(_nodeKey(MiningPlanetId.marsFrontier))));
      await tester.pump();
      expect(
        tester.widget<Text>(find.byKey(const Key('star-map-sheet-title'))).data,
        'Mars Frontier',
      );

      await _pumpMap(
        tester,
        view: StarMapView.from(state: _stateWith(), content: _content),
      );
      expect(
        tester.widget<Text>(find.byKey(const Key('star-map-sheet-title'))).data,
        'Lunar Frontier',
      );
      expect(tester.takeException(), isNull);
    });

    for (final (action, before, after) in [
      (
        'survey',
        _stateWith(
          cash: 200000,
          technology: const TechnologyLevels(surveying: 3),
          sites: _commissioned(MiningPlanetId.homeworld),
        ),
        _stateWith(
          cash: 190000,
          technology: const TechnologyLevels(surveying: 3),
          surveyedPlanets: const {MiningPlanetId.lunarFrontier},
          sites: _commissioned(MiningPlanetId.homeworld),
        ),
      ),
      (
        'unlock',
        _stateWith(
          cash: 190000,
          technology: const TechnologyLevels(surveying: 3),
          surveyedPlanets: const {MiningPlanetId.lunarFrontier},
          sites: _commissioned(MiningPlanetId.homeworld),
        ),
        _stateWith(
          technology: const TechnologyLevels(surveying: 3),
          unlockedPlanets: const {
            MiningPlanetId.homeworld,
            MiningPlanetId.lunarFrontier,
          },
          activePlanet: MiningPlanetId.lunarFrontier,
          sites: _commissioned(MiningPlanetId.homeworld),
        ),
      ),
      (
        'travel',
        _lunarHeldMarsSurveyed(active: MiningPlanetId.homeworld),
        _lunarHeldMarsSurveyed(),
      ),
    ]) {
      testWidgets('$action from the suggested sheet keeps showing that body', (
        tester,
      ) async {
        Text title() =>
            tester.widget(find.byKey(const Key('star-map-sheet-title')));
        await _pumpMap(
          tester,
          view: StarMapView.from(state: before, content: _content),
        );
        expect(title().data, 'Lunar Frontier');
        await tester.tap(
          find.byKey(Key('mining-star-map-$action-lunarFrontier')),
        );
        await _pumpMap(
          tester,
          view: StarMapView.from(state: after, content: _content),
        );
        expect(title().data, 'Lunar Frontier');
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('one cash short shows exact grouped numbers in the bubble '
        'and semantics, with a disabled rocket', (tester) async {
      final semantics = tester.ensureSemantics();
      final unlocked = <MiningPlanetId>[];
      await _pumpMap(
        tester,
        view: StarMapView.from(
          state: _lunarHeldMarsSurveyed(cash: 9499999, lunarCommissioned: 3),
          content: _content,
        ),
        onUnlock: unlocked.add,
      );
      expect(
        tester.widget<Text>(find.byKey(const Key('star-map-sheet-title'))).data,
        'Mars Frontier',
      );
      expect(
        tester
            .getSemantics(
              find.byKey(Key(_nodeKey(MiningPlanetId.marsFrontier))),
            )
            .label,
        'Mars Frontier, surveyed',
      );
      final masteryChip = find.byKey(
        const Key('star-map-requirement-marsFrontier-mastery'),
      );
      final surveyingChip = find.byKey(
        const Key('star-map-requirement-marsFrontier-surveying'),
      );
      final cashChip = find.byKey(
        const Key('star-map-requirement-marsFrontier-cash'),
      );
      expect(
        find.descendant(of: masteryChip, matching: find.byIcon(Icons.check)),
        findsOneWidget,
      );
      expect(
        find.descendant(of: surveyingChip, matching: find.byIcon(Icons.check)),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('star-map-bar-marsFrontier-cash')),
        findsOneWidget,
      );
      expect(tester.getSemantics(cashChip).label, 'Cash 9,499,999 / 9,500,000');
      expect(tester.getSemantics(masteryChip).label, 'Mastery 3 / 3');
      expect(tester.getSemantics(surveyingChip).label, 'Surveying 5 / 5');

      await tester.tap(cashChip);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('9,499,999 / 9,500,000'), findsOneWidget);

      final rocket = find.byKey(
        const Key('mining-star-map-unlock-marsFrontier'),
      );
      final rocketSemantics = tester.getSemantics(rocket);
      expect(
        rocketSemantics.label,
        'Unlock Mars Frontier for 9,500,000 cash. Not enough cash.',
      );
      expect(
        rocketSemantics.getSemanticsData().flagsCollection.isEnabled,
        ui.Tristate.isFalse,
      );
      await tester.tap(rocket);
      await tester.pump();
      expect(unlocked, isEmpty);
      expect(tester.takeException(), isNull);
      semantics.dispose();
    });

    testWidgets('a short mastery requirement disables the rocket even when '
        'Surveying and cash are met', (tester) async {
      final semantics = tester.ensureSemantics();
      final unlocked = <MiningPlanetId>[];
      await _pumpMap(
        tester,
        view: StarMapView.from(
          state: _lunarHeldMarsSurveyed(cash: 9500000, lunarCommissioned: 1),
          content: _content,
        ),
        onUnlock: unlocked.add,
      );
      final masteryChip = find.byKey(
        const Key('star-map-requirement-marsFrontier-mastery'),
      );
      final bar = tester.widget<FractionallySizedBox>(
        find.descendant(
          of: masteryChip,
          matching: find.byKey(const Key('star-map-bar-marsFrontier-mastery')),
        ),
      );
      expect(bar.widthFactor, closeTo(1 / 3, 1e-9));
      expect(
        find.descendant(of: masteryChip, matching: find.byIcon(Icons.check)),
        findsNothing,
      );
      for (final kind in const ['surveying', 'cash']) {
        final chip = find.byKey(Key('star-map-requirement-marsFrontier-$kind'));
        expect(
          find.descendant(of: chip, matching: find.byIcon(Icons.check)),
          findsOneWidget,
          reason: kind,
        );
      }
      final surveyingChip = find.byKey(
        const Key('star-map-requirement-marsFrontier-surveying'),
      );
      final cashChip = find.byKey(
        const Key('star-map-requirement-marsFrontier-cash'),
      );
      expect(tester.getSemantics(masteryChip).label, 'Mastery 1 / 3');
      expect(tester.getSemantics(surveyingChip).label, 'Surveying 5 / 5');
      expect(tester.getSemantics(cashChip).label, 'Cash 9,500,000 / 9,500,000');
      await tester.tap(masteryChip);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('1 / 3'), findsOneWidget);
      final rocket = find.byKey(
        const Key('mining-star-map-unlock-marsFrontier'),
      );
      final rocketSemantics = tester.getSemantics(rocket);
      expect(
        rocketSemantics.label,
        'Unlock Mars Frontier for 9,500,000 cash. '
        'Commission every Lunar Frontier site first.',
      );
      expect(
        rocketSemantics.getSemanticsData().flagsCollection.isEnabled,
        ui.Tristate.isFalse,
      );
      await tester.tap(rocket);
      await tester.pump();
      expect(unlocked, isEmpty);
      expect(tester.takeException(), isNull);
      semantics.dispose();
    });
  });

  group('StarMapScreen layout', () {
    for (final textScale in const [1.0, 1.3]) {
      for (final (viewport, padding, label) in [
        (
          const Size(360, 640),
          const EdgeInsets.only(top: 24),
          '360x640 status bar',
        ),
        (const Size(390, 844), EdgeInsets.zero, '390x844'),
        (const Size(430, 932), EdgeInsets.zero, '430x932'),
        (const Size(874, 402), EdgeInsets.zero, '874x402'),
      ]) {
        testWidgets('all bodies, names, pips and chrome are clear at $label '
            'text $textScale', (tester) async {
          await _pumpMap(
            tester,
            view: StarMapView.from(state: _allMastered(), content: _content),
            viewport: viewport,
            padding: padding,
            textScale: textScale,
          );
          expect(tester.takeException(), isNull);
          final rects = <String, Rect>{};
          for (final id in MiningPlanetId.values) {
            rects['${id.name} node'] = tester.getRect(
              find.byKey(Key(_nodeKey(id))),
            );
            rects['${id.name} name'] = tester.getRect(
              find.byKey(Key(_nameKey(id))),
            );
            rects['${id.name} pips'] = tester.getRect(
              find.byKey(Key(_pipsKey(id))),
            );
          }
          final chrome = <String, Rect>{
            'sheet': _rect(tester, 'star-map-sheet'),
            'cash': _rect(tester, 'mining-cash-chip'),
            'cargo': _rect(tester, 'mining-cargo-gauge'),
            'relaunch': _rect(tester, 'star-map-relaunch'),
            'nav': _rect(tester, 'mining-bottom-navigation'),
            'title': _rect(tester, 'star-map-title'),
          };
          final bodyEntries = rects.entries.toList();
          for (var i = 0; i < bodyEntries.length; i++) {
            for (var j = i + 1; j < bodyEntries.length; j++) {
              _expectNoOverlap(
                bodyEntries[i].value,
                bodyEntries[j].value,
                '${bodyEntries[i].key} vs ${bodyEntries[j].key}',
              );
            }
            for (final entry in chrome.entries) {
              _expectNoOverlap(
                bodyEntries[i].value,
                entry.value,
                '${bodyEntries[i].key} vs ${entry.key}',
              );
            }
          }
          final chromeEntries = chrome.entries.toList();
          for (var i = 0; i < chromeEntries.length; i++) {
            for (var j = i + 1; j < chromeEntries.length; j++) {
              _expectNoOverlap(
                chromeEntries[i].value,
                chromeEntries[j].value,
                '${chromeEntries[i].key} vs ${chromeEntries[j].key}',
              );
            }
          }
          for (final id in MiningPlanetId.values) {
            final r = rects['${id.name} node']!;
            expect(r.width, greaterThanOrEqualTo(44 - 1e-6));
            expect(r.height, greaterThanOrEqualTo(44 - 1e-6));
          }
          final screen = Offset.zero & viewport;
          for (final entry in {...rects, ...chrome}.entries) {
            expect(
              entry.value.left,
              greaterThanOrEqualTo(-.5),
              reason: '${entry.key} leaves the left edge',
            );
            expect(
              entry.value.right,
              lessThanOrEqualTo(screen.right + .5),
              reason: '${entry.key} leaves the right edge',
            );
            expect(
              entry.value.top,
              greaterThanOrEqualTo(-.5),
              reason: '${entry.key} leaves the top edge',
            );
            expect(
              entry.value.bottom,
              lessThanOrEqualTo(screen.bottom + .5),
              reason: '${entry.key} leaves the bottom edge',
            );
          }
        });
      }
    }

    testWidgets('compact portrait scrolling keeps visible bodies clear of the '
        'title chrome', (tester) async {
      await _pumpMap(
        tester,
        view: StarMapView.from(
          state: _allMastered(relaunchCount: 1),
          content: _content,
        ),
        viewport: const Size(320, 568),
        padding: const EdgeInsets.only(top: 20),
        textScale: 1.5,
        productionWrapper: true,
      );
      expect(tester.takeException(), isNull);
      final scrollFinder = find.byKey(const Key('star-map-scroll'));
      final scroll = tester.getRect(scrollFinder);
      final fixedChrome = <String, Rect>{
        'sheet': _rect(tester, 'star-map-sheet'),
        'cash': _rect(tester, 'mining-cash-chip'),
        'nav': _rect(tester, 'mining-bottom-navigation'),
      };
      final headerChrome = <String, Finder>{
        'relaunch': find.byKey(const Key('star-map-relaunch')),
        'title': find.byKey(const Key('star-map-title')),
      };
      final bodyFinders = <String, Finder>{};
      for (final id in MiningPlanetId.values) {
        for (final key in [_nodeKey(id), _nameKey(id), _pipsKey(id)]) {
          bodyFinders[key] = find.byKey(Key(key));
        }
      }
      bodyFinders['star-map-pin-ioFrontier'] = find.byKey(
        const Key('star-map-pin-ioFrontier'),
      );
      final checked = <String>{};

      void expectVisibleBodiesClear() {
        for (final entry in bodyFinders.entries) {
          final visibleBody = tester.getRect(entry.value).intersect(scroll);
          if (visibleBody.width <= 0 || visibleBody.height <= 0) continue;
          checked.add(entry.key);
          for (final chromeEntry in fixedChrome.entries) {
            _expectNoOverlap(
              visibleBody,
              chromeEntry.value,
              '${entry.key} visible vs ${chromeEntry.key}',
            );
          }
          for (final chromeEntry in headerChrome.entries) {
            final visibleChrome = tester
                .getRect(chromeEntry.value)
                .intersect(scroll);
            if (visibleChrome.width <= 0 || visibleChrome.height <= 0) {
              continue;
            }
            _expectNoOverlap(
              visibleBody,
              visibleChrome,
              '${entry.key} visible vs ${chromeEntry.key}',
            );
          }
        }
      }

      expectVisibleBodiesClear();
      final position = tester
          .state<ScrollableState>(
            find.descendant(
              of: scrollFinder,
              matching: find.byType(Scrollable),
            ),
          )
          .position;
      expect(position.maxScrollExtent, greaterThan(0));
      position.jumpTo(position.maxScrollExtent);
      await tester.pump();
      expectVisibleBodiesClear();
      position.jumpTo(0);
      await tester.pump();
      expect(
        checked,
        containsAll(bodyFinders.keys),
        reason:
            'every body node, name, pips and pin must be checked when visible',
      );
    });

    testWidgets('compact portrait pins clear every body name and pips', (
      tester,
    ) async {
      for (final active in MiningPlanetId.values) {
        await _pumpMap(
          tester,
          view: StarMapView.from(
            state: _allMastered(active: active),
            content: _content,
          ),
          viewport: const Size(360, 640),
          padding: const EdgeInsets.only(top: 24),
          textScale: 1.3,
        );
        expect(tester.takeException(), isNull);
        final pin = tester.getRect(
          find.byKey(Key('star-map-pin-${active.name}')),
        );
        for (final id in MiningPlanetId.values) {
          _expectNoOverlap(
            pin,
            tester.getRect(find.byKey(Key(_nodeKey(id)))),
            '${active.name} pin vs ${id.name} node',
          );
          _expectNoOverlap(
            pin,
            tester.getRect(find.byKey(Key(_nameKey(id)))),
            '${active.name} pin vs ${id.name} name',
          );
          _expectNoOverlap(
            pin,
            tester.getRect(find.byKey(Key(_pipsKey(id)))),
            '${active.name} pin vs ${id.name} pips',
          );
        }
      }
    });

    testWidgets('padded 568x320 landscape keeps the unmet bar and rocket '
        'visible', (tester) async {
      for (final padding in const [
        EdgeInsets.symmetric(horizontal: 24),
        EdgeInsets.symmetric(horizontal: 48),
      ]) {
        await _pumpMap(
          tester,
          view: StarMapView.from(
            state: _lunarHeldMarsSurveyed(cash: 9500000),
            content: _content,
          ),
          viewport: const Size(568, 320),
          padding: padding,
          textScale: 1.3,
          productionWrapper: true,
        );
        expect(tester.takeException(), isNull);
        final bar = find.byKey(const Key('star-map-bar-marsFrontier-mastery'));
        expect(bar, findsOneWidget);
        expect(tester.getRect(bar).width, greaterThan(0));
        final rocket = tester.getRect(
          find.byKey(const Key('mining-star-map-unlock-marsFrontier')),
        );
        expect(rocket.width, greaterThanOrEqualTo(52));
        expect(rocket.height, greaterThanOrEqualTo(44));
        final screen = Offset.zero & const Size(568, 320);
        for (final entry in {
          'sheet': _rect(tester, 'star-map-sheet'),
          'rocket': rocket,
        }.entries) {
          expect(entry.value.left, greaterThanOrEqualTo(screen.left - .5));
          expect(entry.value.right, lessThanOrEqualTo(screen.right + .5));
          expect(entry.value.top, greaterThanOrEqualTo(screen.top - .5));
          expect(entry.value.bottom, lessThanOrEqualTo(screen.bottom + .5));
        }
        _expectNoOverlap(
          _rect(tester, 'star-map-sheet'),
          _rect(tester, 'mining-bottom-navigation'),
          'sheet vs nav at padding ${padding.left}',
        );
      }
    });

    testWidgets(
      '568x320 text 1.3 overflows nothing, only the canvas scrolls, and the '
      'sheet and navigation stay fixed',
      (tester) async {
        await _pumpMap(
          tester,
          view: StarMapView.from(
            state: MiningSave.initial(nowUtc: _start),
            content: _content,
          ),
          viewport: const Size(568, 320),
          textScale: 1.3,
        );
        expect(tester.takeException(), isNull);
        final scroll = find.byKey(const Key('star-map-scroll'));
        expect(scroll, findsOneWidget);
        final nodeBefore = tester.getRect(
          find.byKey(Key(_nodeKey(MiningPlanetId.lunarFrontier))),
        );
        final sheetBefore = _rect(tester, 'star-map-sheet');
        final navBefore = _rect(tester, 'mining-bottom-navigation');

        await tester.drag(scroll, const Offset(0, -40));
        await tester.pump();
        expect(tester.takeException(), isNull);
        final nodeAfter = tester.getRect(
          find.byKey(Key(_nodeKey(MiningPlanetId.lunarFrontier))),
        );
        expect(nodeAfter.top, lessThan(nodeBefore.top));
        expect(_rect(tester, 'star-map-sheet'), sheetBefore);
        expect(_rect(tester, 'mining-bottom-navigation'), navBefore);
        _expectNoOverlap(
          _rect(tester, 'star-map-sheet'),
          _rect(tester, 'mining-bottom-navigation'),
          'sheet vs navigation',
        );
      },
    );

    testWidgets('568x320 text 1.3 surveyed sheet fits one unmet requirement', (
      tester,
    ) async {
      await _pumpMap(
        tester,
        view: StarMapView.from(
          state: _lunarHeldMarsSurveyed(cash: 9500000),
          content: _content,
        ),
        viewport: const Size(568, 320),
        textScale: 1.3,
      );
      expect(tester.takeException(), isNull);
      final bar = find.byKey(const Key('star-map-bar-marsFrontier-mastery'));
      expect(bar, findsOneWidget);
      expect(tester.getRect(bar).width, greaterThan(0));
      final sheet = _rect(tester, 'star-map-sheet');
      _expectNoOverlap(
        sheet,
        _rect(tester, 'mining-cargo-gauge'),
        'sheet vs cargo gauge',
      );
      final rocket = find.byKey(
        const Key('mining-star-map-unlock-marsFrontier'),
      );
      expect(rocket, findsOneWidget);
      final rocketRect = tester.getRect(rocket);
      expect(rocketRect.width, greaterThanOrEqualTo(52));
      expect(rocketRect.height, greaterThanOrEqualTo(44));
      final screen = Offset.zero & const Size(568, 320);
      for (final entry in {'sheet': sheet, 'rocket': rocketRect}.entries) {
        final rect = entry.value;
        expect(
          rect.left,
          greaterThanOrEqualTo(screen.left - .5),
          reason: '${entry.key} leaves the left edge',
        );
        expect(
          rect.right,
          lessThanOrEqualTo(screen.right + .5),
          reason: '${entry.key} leaves the right edge',
        );
        expect(
          rect.top,
          greaterThanOrEqualTo(screen.top - .5),
          reason: '${entry.key} leaves the top edge',
        );
        expect(
          rect.bottom,
          lessThanOrEqualTo(screen.bottom + .5),
          reason: '${entry.key} leaves the bottom edge',
        );
      }
    });

    testWidgets('390x844 text 0.85 keeps at least the 124dp sheet slot', (
      tester,
    ) async {
      await _pumpMap(
        tester,
        view: StarMapView.from(
          state: _lunarHeldMarsSurveyed(cash: 8200000),
          content: _content,
        ),
        viewport: const Size(390, 844),
        textScale: 0.85,
      );
      expect(tester.takeException(), isNull);
      final sheet = _rect(tester, 'star-map-sheet');
      expect(sheet.height, greaterThanOrEqualTo(124));
      final rocket = tester.getRect(
        find.byKey(const Key('mining-star-map-unlock-marsFrontier')),
      );
      expect(rocket.left, greaterThanOrEqualTo(sheet.left - .5));
      expect(rocket.right, lessThanOrEqualTo(sheet.right + .5));
      expect(rocket.top, greaterThanOrEqualTo(sheet.top - .5));
      expect(rocket.bottom, lessThanOrEqualTo(sheet.bottom + .5));
      expect(rocket.bottom, lessThanOrEqualTo(844 + .5));
    });

    testWidgets('short viewports fit the sheet clear of HUD and navigation', (
      tester,
    ) async {
      for (final (viewport, textScale) in [
        (const Size(568, 280), 1.3),
        (const Size(568, 280), 0.85),
        (const Size(360, 400), 0.85),
        (const Size(360, 380), 0.85),
        (const Size(320, 330), 0.85),
      ]) {
        await _pumpMap(
          tester,
          view: StarMapView.from(state: _allMastered(), content: _content),
          viewport: viewport,
          textScale: textScale,
          cash: 214600000,
          productionWrapper: true,
        );
        expect(tester.takeException(), isNull);
        final sheet = _rect(tester, 'star-map-sheet');
        expect(sheet.height, greaterThan(0));
        final chrome = {
          'relaunch': _rect(tester, 'star-map-relaunch'),
          'cash': _rect(tester, 'mining-cash-chip'),
          'cargo': _rect(tester, 'mining-cargo-gauge'),
          'title': _rect(tester, 'star-map-title'),
          'sheet': sheet,
          'nav': _rect(tester, 'mining-bottom-navigation'),
        };
        final entries = chrome.entries.toList();
        for (var i = 0; i < entries.length; i++) {
          for (var j = i + 1; j < entries.length; j++) {
            _expectNoOverlap(
              entries[i].value,
              entries[j].value,
              '${entries[i].key} vs ${entries[j].key} at '
              '${viewport.width}x${viewport.height} scale $textScale',
            );
          }
        }
      }
    });

    testWidgets('568x280 text 1.4 and 1.5 surveyed sheets scroll without '
        'overflow', (tester) async {
      for (final textScale in const [1.4, 1.5]) {
        await _pumpMap(
          tester,
          view: StarMapView.from(
            state: _lunarHeldMarsSurveyed(cash: 9500000),
            content: _content,
          ),
          viewport: const Size(568, 280),
          textScale: textScale,
          cash: 9500000,
          productionWrapper: true,
        );
        expect(tester.takeException(), isNull);
        final sheet = _rect(tester, 'star-map-sheet');
        expect(sheet.height, greaterThan(0));
        _expectNoOverlap(
          sheet,
          _rect(tester, 'mining-cargo-gauge'),
          'sheet vs cargo at scale $textScale',
        );
        _expectNoOverlap(
          sheet,
          _rect(tester, 'mining-bottom-navigation'),
          'sheet vs nav at scale $textScale',
        );
        final sheetScroll = find.descendant(
          of: find.byKey(const Key('star-map-sheet')),
          matching: find.byType(Scrollable),
        );
        final position = tester.state<ScrollableState>(sheetScroll).position;
        expect(position.maxScrollExtent, greaterThan(0));
        position.jumpTo(position.maxScrollExtent);
        await tester.pump();
        expect(tester.takeException(), isNull);
      }
    });

    for (final viewport in const [Size(640, 360), Size(568, 320)]) {
      testWidgets(
        'landscape ${viewport.width.toInt()}x${viewport.height.toInt()} '
        'text 1.3 real cash clears every body and chrome',
        (tester) async {
          await _pumpMap(
            tester,
            view: StarMapView.from(state: _allMastered(), content: _content),
            viewport: viewport,
            textScale: 1.3,
            cash: 214600000,
            productionWrapper: true,
          );
          expect(tester.takeException(), isNull);
          await _expectLandscapeClear(tester, viewport);
          expect(find.byKey(const Key('star-map-relaunch')), findsOneWidget);
          expect(find.text(formatMiningCash(214600000)), findsOneWidget);
        },
      );
    }

    testWidgets('padded 568x320 landscape keeps Relaunch clear of the sheet', (
      tester,
    ) async {
      await _pumpMap(
        tester,
        view: StarMapView.from(state: _allMastered(), content: _content),
        viewport: const Size(568, 320),
        padding: const EdgeInsets.symmetric(horizontal: 48),
        textScale: 1.3,
        cash: 214600000,
        productionWrapper: true,
      );
      expect(tester.takeException(), isNull);
      final relaunch = _rect(tester, 'star-map-relaunch');
      final sheet = _rect(tester, 'star-map-sheet');
      expect(
        relaunch.right,
        lessThanOrEqualTo(sheet.left - 6 + .5),
        reason:
            'Relaunch must preserve the landscape sheet gap: '
            '$relaunch vs $sheet',
      );
      await _expectLandscapeClear(tester, const Size(568, 320));
    });

    testWidgets('padded 568x320 landscape keeps body names clear of other '
        'discs', (tester) async {
      await _pumpMap(
        tester,
        view: StarMapView.from(
          state: _stateWith(unlockedPlanets: MiningPlanetId.values.toSet()),
          content: _content,
        ),
        viewport: const Size(568, 320),
        padding: const EdgeInsets.symmetric(horizontal: 48),
        textScale: 1.3,
        productionWrapper: true,
      );
      expect(tester.takeException(), isNull);
      final scroll = tester.getRect(find.byKey(const Key('star-map-scroll')));
      final overlaps = <String>[];
      for (final namedBody in MiningPlanetId.values) {
        final name = tester.getRect(find.byKey(Key(_nameKey(namedBody))));
        expect(name.left, greaterThanOrEqualTo(scroll.left - .5));
        expect(name.right, lessThanOrEqualTo(scroll.right + .5));
        for (final discBody in MiningPlanetId.values) {
          if (discBody == namedBody) continue;
          final disc = tester.getRect(find.byKey(Key(_nodeKey(discBody))));
          if (name.overlaps(disc)) {
            overlaps.add(
              '${namedBody.name} name vs ${discBody.name} disc: '
              '$name vs $disc',
            );
          }
        }
      }
      expect(overlaps, isEmpty);
    });

    testWidgets('padded 568x320 landscape gives the sheet title room for its '
        'longest word', (tester) async {
      double longestWordWidth(String name) {
        const style = TextStyle(
          fontFamily: 'Orbitron',
          fontSize: 15,
          fontWeight: FontWeight.w700,
          height: 1.15,
        );
        var width = 0.0;
        for (final word in name.split(' ')) {
          final painter = TextPainter(
            text: TextSpan(text: word, style: style),
            textDirection: ui.TextDirection.ltr,
            textScaler: const TextScaler.linear(1.3),
          )..layout();
          width = width < painter.width ? painter.width : width;
          painter.dispose();
        }
        return width;
      }

      for (final (state, name) in [
        (_lunarHeldMarsSurveyed(cash: 9500000), 'Mars Frontier'),
        (
          _stateWith(
            unlockedPlanets: MiningPlanetId.values.toSet(),
            activePlanet: MiningPlanetId.ioFrontier,
          ),
          'Homeworld',
        ),
      ]) {
        await _pumpMap(
          tester,
          view: StarMapView.from(state: state, content: _content),
          viewport: const Size(568, 320),
          padding: const EdgeInsets.symmetric(horizontal: 48),
          textScale: 1.3,
          productionWrapper: true,
        );
        expect(tester.takeException(), isNull);
        final title = find.byKey(const Key('star-map-sheet-title'));
        expect(tester.widget<Text>(title).data, name);
        expect(
          tester.getRect(title).width,
          greaterThanOrEqualTo(longestWordWidth(name)),
        );
      }
    });

    for (final (viewport, padding) in const [
      (Size(568, 320), EdgeInsets.zero),
      (Size(640, 360), EdgeInsets.symmetric(horizontal: 48)),
      (Size(568, 320), EdgeInsets.symmetric(horizontal: 48)),
    ]) {
      testWidgets('small landscape $viewport $padding shows the whole surveyed '
          'sheet and a tappable rocket', (tester) async {
        final unlocks = <MiningPlanetId>[];
        await _pumpMap(
          tester,
          view: StarMapView.from(
            state: _lunarHeldMarsSurveyed(cash: 9500000, lunarCommissioned: 3),
            content: _content,
          ),
          viewport: viewport,
          padding: padding,
          onUnlock: unlocks.add,
          productionWrapper: true,
        );
        expect(tester.takeException(), isNull);
        final sheet = _rect(tester, 'star-map-sheet');
        for (final key in [
          'star-map-sheet-title',
          for (final site in _content.planet(MiningPlanetId.marsFrontier).sites)
            'star-map-resource-marsFrontier-${site.resource.name}',
          'mining-star-map-unlock-marsFrontier',
        ]) {
          final rect = _rect(tester, key);
          expect(rect.top, greaterThanOrEqualTo(sheet.top), reason: key);
          expect(rect.bottom, lessThanOrEqualTo(sheet.bottom), reason: key);
        }
        _expectNoOverlap(
          sheet,
          _rect(tester, 'mining-cargo-gauge'),
          'sheet vs cargo gauge',
        );
        _expectNoOverlap(
          sheet,
          _rect(tester, 'mining-bottom-navigation'),
          'sheet vs navigation',
        );
        await tester.tap(
          find.byKey(const Key('mining-star-map-unlock-marsFrontier')),
        );
        expect(unlocks, [MiningPlanetId.marsFrontier]);
      });
    }

    testWidgets('the sheet action stays inside the sheet when its header has '
        'to scroll', (tester) async {
      for (final (viewport, textScale) in const [
        (Size(568, 280), 1.5),
        (Size(568, 320), 2.0),
        (Size(360, 380), 1.0),
      ]) {
        final unlocks = <MiningPlanetId>[];
        await _pumpMap(
          tester,
          view: StarMapView.from(
            state: _lunarHeldMarsSurveyed(cash: 9500000, lunarCommissioned: 3),
            content: _content,
          ),
          viewport: viewport,
          textScale: textScale,
          onUnlock: unlocks.add,
          productionWrapper: true,
        );
        expect(tester.takeException(), isNull);
        final sheet = _rect(tester, 'star-map-sheet');
        final rocket = _rect(tester, 'mining-star-map-unlock-marsFrontier');
        expect(rocket.top, greaterThanOrEqualTo(sheet.top));
        expect(rocket.bottom, lessThanOrEqualTo(sheet.bottom));
        await tester.tap(
          find.byKey(const Key('mining-star-map-unlock-marsFrontier')),
        );
        expect(unlocks, [MiningPlanetId.marsFrontier]);
      }
    });

    for (final (padding, textScale) in const [
      (EdgeInsets.symmetric(horizontal: 48), 1.0),
      (EdgeInsets.zero, 1.3),
      (EdgeInsets.symmetric(horizontal: 48), 2.0),
      (EdgeInsets.symmetric(horizontal: 48), 3.0),
    ]) {
      testWidgets('568x320 $padding text $textScale keeps a detected name '
          'readable beside a reachable survey pill', (tester) async {
        final surveys = <MiningPlanetId>[];
        await _pumpMap(
          tester,
          view: StarMapView.from(
            state: _stateWith(
              cash: 9500000,
              unlockedPlanets: const {
                MiningPlanetId.homeworld,
                MiningPlanetId.lunarFrontier,
              },
              activePlanet: MiningPlanetId.lunarFrontier,
              sites: _commissioned(MiningPlanetId.homeworld),
            ),
            content: _content,
          ),
          viewport: const Size(568, 320),
          padding: padding,
          textScale: textScale,
          onSurvey: surveys.add,
          productionWrapper: true,
        );
        expect(tester.takeException(), isNull);
        final title = find.byKey(const Key('star-map-sheet-title'));
        expect(tester.widget<Text>(title).data, 'Mars Frontier');
        // Text 2.0 and up cannot fit the word beside any art in this sheet.
        if (textScale < 2) {
          final paragraph = tester.renderObject<RenderParagraph>(
            find.descendant(of: title, matching: find.byType(RichText)),
          );
          expect(
            paragraph.size.width,
            greaterThanOrEqualTo(
              paragraph.getMinIntrinsicWidth(double.infinity) - .5,
            ),
          );
          expect(paragraph.didExceedMaxLines, isFalse);
        }
        final sheet = _rect(tester, 'star-map-sheet');
        final pill = _rect(tester, 'mining-star-map-survey-marsFrontier');
        expect(pill.height, greaterThanOrEqualTo(44));
        expect(pill.left, greaterThanOrEqualTo(sheet.left));
        expect(pill.right, lessThanOrEqualTo(sheet.right));
        expect(pill.top, greaterThanOrEqualTo(sheet.top));
        expect(pill.bottom, lessThanOrEqualTo(sheet.bottom));
        await tester.tap(
          find.byKey(const Key('mining-star-map-survey-marsFrontier')),
        );
        expect(surveys, [MiningPlanetId.marsFrontier]);
      });
    }

    testWidgets('small landscape sheets never truncate the site count or '
        'production rate', (tester) async {
      final landing = _content.site(MiningSiteId.landingBasin);
      final state = _stateWith(
        sites: {
          MiningSiteId.landingBasin: SiteProgress(
            stage: MiningSiteStage.built,
            commissioned: false,
            storedAmount: 0,
            rigPlacements: [
              MiningRigPlacement(
                tier: RigTier.t5,
                cell: deployableMiningCells(landing).first,
              ),
            ],
          ),
        },
      );
      for (final (viewport, padding, textScale) in const [
        (Size(568, 320), EdgeInsets.zero, 1.0),
        (Size(640, 360), EdgeInsets.symmetric(horizontal: 48), 1.0),
        (Size(667, 375), EdgeInsets.zero, 1.3),
        (Size(568, 320), EdgeInsets.zero, 1.3),
      ]) {
        await _pumpMap(
          tester,
          view: StarMapView.from(state: state, content: _content),
          viewport: viewport,
          padding: padding,
          textScale: textScale,
          productionWrapper: true,
        );
        await tester.tap(find.byKey(Key(_nodeKey(MiningPlanetId.homeworld))));
        await tester.pump();
        expect(tester.takeException(), isNull);
        for (final chip in const ['sites', 'rate']) {
          final paragraph = tester.renderObject<RenderParagraph>(
            find.descendant(
              of: find.descendant(
                of: find.byKey(Key('star-map-$chip-homeworld')),
                matching: find.byType(Text),
              ),
              matching: find.byType(RichText),
            ),
          );
          expect(
            paragraph.size.width,
            greaterThanOrEqualTo(
              paragraph.getMaxIntrinsicWidth(double.infinity) - .5,
            ),
            reason: '$chip at $viewport $padding text $textScale',
          );
        }
        _expectNoOverlap(
          _rect(tester, 'star-map-rate-homeworld'),
          _rect(tester, 'mining-star-map-here-homeworld'),
          'rate vs here marker',
        );
      }
    });

    for (final (viewport, padding) in const [
      (Size(360, 640), EdgeInsets.only(top: 24)),
      (Size(320, 568), EdgeInsets.only(top: 20)),
      (Size(390, 844), EdgeInsets.zero),
      (Size(430, 932), EdgeInsets.zero),
      (Size(768, 1024), EdgeInsets.zero),
      (Size(874, 402), EdgeInsets.zero),
      (Size(1180, 820), EdgeInsets.zero),
    ]) {
      testWidgets('large accessibility text keeps map names clear at '
          '$viewport', (tester) async {
        for (final textScale in const [1.0, 1.3, 1.5, 2.0, 3.0]) {
          await _pumpMap(
            tester,
            view: StarMapView.from(state: _allMastered(), content: _content),
            viewport: viewport,
            padding: padding,
            textScale: textScale,
            productionWrapper: true,
          );
          // Only the map is under test; HUD chips have their own limits.
          tester.takeException();
          final overlaps = <String>[];
          for (final named in MiningPlanetId.values) {
            final name = _rect(tester, _nameKey(named));
            for (final other in MiningPlanetId.values) {
              if (other == named) continue;
              for (final key in [
                _nodeKey(other),
                _nameKey(other),
                _pipsKey(other),
              ]) {
                if (name.overlaps(_rect(tester, key))) {
                  overlaps.add('${named.name} name vs $key: $name');
                }
              }
            }
          }
          expect(overlaps, isEmpty, reason: 'text $textScale');
        }
      });
    }

    testWidgets('renders identically with animations disabled', (tester) async {
      final view = StarMapView.from(
        state: _lunarHeldMarsSurveyed(),
        content: _content,
      );
      await _pumpMap(
        tester,
        view: view,
        viewport: const Size(430, 932),
        textScale: 1.3,
        disableAnimations: false,
      );
      final animated = _screenSnapshot(tester);

      await _pumpMap(
        tester,
        view: view,
        viewport: const Size(430, 932),
        textScale: 1.3,
        disableAnimations: true,
      );
      final reduced = _screenSnapshot(tester);
      expect(reduced, equals(animated));
    });
  });
}
