import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:horologium/game/resources/resource_type.dart';
import 'package:horologium/mining/mining_amount.dart';
import 'package:horologium/mining/mining_content.dart';
import 'package:horologium/mining/mining_state.dart';
import 'package:horologium/mining/mining_stockpile.dart';
import 'package:horologium/mining/presentation/mining_dashed_border.dart';
import 'package:horologium/mining/presentation/stockpile_sheet.dart';

import '../../support/test_fonts.dart';

final _content = MiningContentRegistry.stellarMining();
final _now = DateTime.utc(2026, 8, 26, 12);

MiningSave _state({
  Set<MiningSiteId> built = const {MiningSiteId.landingBasin},
  Set<MiningPlanetId> unlockedPlanets = const {MiningPlanetId.homeworld},
  Map<ResourceType, int> stock = const {},
  Map<ResourceType, int?> keep = const {},
  Map<MiningSiteId, double> cargo = const {},
  int relaunchCount = 0,
}) {
  final base = MiningSave.initial(nowUtc: _now);
  return base.copyWith(
    unlockedPlanetIds: unlockedPlanets,
    relaunchCount: relaunchCount,
    stock: {
      for (final resource in ResourceType.values)
        resource: stock[resource] ?? 0,
    },
    keep: {
      for (final resource in ResourceType.values)
        resource: keep.containsKey(resource) ? keep[resource] : 0,
    },
    sites: {
      ...base.sites,
      for (final site in MiningSiteId.values)
        if (built.contains(site) || cargo.containsKey(site))
          site: base.sites[site]!.copyWith(
            stage: built.contains(site)
                ? MiningSiteStage.built
                : MiningSiteStage.prospect,
            storedAmount: cargo[site] ?? 0,
          ),
    },
  );
}

MiningSave _allResourcesState() {
  final stock = <ResourceType, int>{};
  final keep = <ResourceType, int?>{};
  for (final (index, resource) in ResourceType.values.indexed) {
    stock[resource] = (index + 1) * 100;
    keep[resource] = index.isEven ? null : 100;
  }
  return _state(
    built: MiningSiteId.values.toSet(),
    unlockedPlanets: MiningPlanetId.values.toSet(),
    stock: stock,
    keep: keep,
    cargo: const {MiningSiteId.landingBasin: 12.5},
  );
}

MaterialApp _app(Widget home) => MaterialApp(
  theme: ThemeData(brightness: Brightness.dark, fontFamily: 'Orbitron'),
  home: home,
);

void _configureViewport(
  WidgetTester tester,
  Size viewport, {
  EdgeInsets safeArea = EdgeInsets.zero,
}) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = viewport;
  if (safeArea != EdgeInsets.zero) {
    final padding = FakeViewPadding(
      left: safeArea.left,
      top: safeArea.top,
      right: safeArea.right,
      bottom: safeArea.bottom,
    );
    tester.view.padding = padding;
    tester.view.viewPadding = padding;
  }
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
    if (safeArea != EdgeInsets.zero) {
      tester.view.resetPadding();
      tester.view.resetViewPadding();
    }
  });
}

Future<void> _pumpSheet(
  WidgetTester tester, {
  required Size viewport,
  EdgeInsets safeArea = EdgeInsets.zero,
  required MiningSave state,
  VoidCallback? onSell,
  void Function(ResourceType, int?)? onSetKeep,
  bool isBusy = false,
}) async {
  _configureViewport(tester, viewport, safeArea: safeArea);
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });
  await tester.pumpWidget(
    _app(
      Scaffold(
        body: StockpileSheet(
          view: StockpileSheetView.from(
            state: state,
            content: _content,
            isBusy: isBusy,
          ),
          content: _content,
          onSell: onSell ?? () {},
          onSetKeep: onSetKeep ?? (_, _) {},
        ),
      ),
    ),
  );
  await tester.pump();
}

/// Pumps a live sheet whose [onSetKeep] updates the state and rebuilds it,
/// like the shell's `_displayNotifier` does after a threshold save.
Future<List<(ResourceType, int?)>> _pumpInteractiveSheet(
  WidgetTester tester, {
  required Size viewport,
  required MiningSave state,
}) async {
  _configureViewport(tester, viewport);
  final notifier = ValueNotifier<StockpileSheetView>(
    StockpileSheetView.from(state: state, content: _content),
  );
  addTearDown(notifier.dispose);
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });
  var current = state;
  final calls = <(ResourceType, int?)>[];
  await tester.pumpWidget(
    _app(
      Scaffold(
        body: ValueListenableBuilder<StockpileSheetView>(
          valueListenable: notifier,
          builder: (context, view, _) => StockpileSheet(
            view: view,
            content: _content,
            onSell: () {},
            onSetKeep: (resource, keep) {
              calls.add((resource, keep));
              current = current.copyWith(
                keep: <ResourceType, int?>{...current.keep, resource: keep},
              );
              notifier.value = StockpileSheetView.from(
                state: current,
                content: _content,
              );
            },
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  return calls;
}

void main() {
  setUpAll(loadProductionTestFonts);
  tearDownAll(restoreProductionFontsInWebTests);

  test(
    'view derives rows, prices, bar fractions, sale and undiscovered count',
    () {
      final state = _state(
        built: const {MiningSiteId.landingBasin, MiningSiteId.carbonRidge},
        cargo: const {MiningSiteId.landingBasin: 12.5},
        stock: const {ResourceType.gold: 50, ResourceType.coal: 250},
        keep: const {ResourceType.gold: null, ResourceType.coal: 100},
        relaunchCount: 1,
      );

      final view = StockpileSheetView.from(state: state, content: _content);

      expect(view.rows.map((row) => row.resource), [
        ResourceType.gold,
        ResourceType.coal,
      ]);
      final gold = view.rows[0];
      expect(gold.name, 'Gold');
      expect(gold.held, 50);
      expect(gold.keep, isNull);
      expect(gold.unitPrice, 6);
      expect(gold.barFraction, 1);
      final coal = view.rows[1];
      expect(coal.name, 'Coal');
      expect(coal.held, 250);
      expect(coal.keep, 100);
      expect(coal.unitPrice, 4.5);
      expect(coal.barFraction, 1);
      expect(view.sale.canSell, isTrue);
      expect(view.sale.projectedValue, 678);
      expect(view.sale.kept, {ResourceType.gold: 12});
      expect(view.undiscoveredCount, 13);
      expect(view.isBusy, isFalse);
    },
  );

  test(
    'bar fraction is clamped held over keep, full for held ALL, empty at keep 0',
    () {
      for (final (held, keep, expected) in [
        (0, null, 0.0),
        (5, null, 1.0),
        (0, 100, 0.0),
        (25, 100, .25),
        (150, 100, 1.0),
        (50, 0, 0.0),
      ]) {
        final state = _state(
          stock: {ResourceType.gold: held},
          keep: {ResourceType.gold: keep},
        );
        final row = StockpileSheetView.from(
          state: state,
          content: _content,
        ).rows.single;
        expect(row.barFraction, expected, reason: 'held=$held keep=$keep');
      }
    },
  );

  test('view exposes the busy sale affordance and busy flag', () {
    final state = _state(cargo: const {MiningSiteId.landingBasin: 10});
    final busy = StockpileSheetView.from(
      state: state,
      content: _content,
      isBusy: true,
    );

    expect(busy.isBusy, isTrue);
    expect(busy.sale.canSell, isFalse);
    expect(busy.sale.label, 'Finishing previous action…');
  });

  testWidgets(
    'sell pill shows revenue and kept tiles, disabled on empty plan',
    (tester) async {
      final state = _state(
        cargo: const {MiningSiteId.landingBasin: 12.5},
        keep: const {ResourceType.gold: 10},
      );
      var sells = 0;
      await _pumpSheet(
        tester,
        viewport: const Size(360, 640),
        state: state,
        onSell: () => sells++,
      );

      final sell = find.byKey(const Key('stockpile-sell'));
      expect(find.byKey(const Key('stockpile-kept-gold')), findsOneWidget);
      expect(
        find.descendant(of: sell, matching: find.text('+10')),
        findsOneWidget,
      );
      expect(
        find.bySemanticsLabel('Sell for 10 cash, keep 10 Gold.'),
        findsOneWidget,
      );
      final sellSize = tester.getSize(sell);
      expect(sellSize.height, greaterThanOrEqualTo(44));
      expect(sellSize.width, greaterThanOrEqualTo(44));
      final tileSize = tester.getSize(
        find.byKey(const Key('stockpile-kept-gold')),
      );
      expect(tileSize.height, greaterThanOrEqualTo(44));
      expect(tileSize.width, greaterThanOrEqualTo(44));

      await tester.tap(sell);
      await tester.pump();
      expect(sells, 1);

      await tester.longPress(sell);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('Sell'), findsOneWidget);
      await tester.pump(const Duration(seconds: 2));

      await tester.tap(find.byKey(const Key('stockpile-kept-gold')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('Gold +10'), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();

      var emptySells = 0;
      await _pumpSheet(
        tester,
        viewport: const Size(360, 640),
        state: _state(),
        onSell: () => emptySells++,
      );
      final emptySell = find.byKey(const Key('stockpile-sell'));
      expect(tester.widget<InkWell>(emptySell).onTap, isNull);
      expect(
        find.descendant(of: emptySell, matching: find.text('+0')),
        findsOneWidget,
      );
      expect(find.bySemanticsLabel('No cargo to sell.'), findsOneWidget);
      expect(find.byKey(const Key('stockpile-kept-gold')), findsNothing);
      await tester.tap(emptySell, warnIfMissed: false);
      await tester.pump();
      expect(emptySells, 0);
    },
  );

  testWidgets('sell card includes the pill border at the inline breakpoint', (
    tester,
  ) async {
    Future<void> expectProbeStacks(
      MiningSave state, {
      required bool hasKeptTile,
    }) async {
      const wideWidth = 500.0;
      await _pumpSheet(
        tester,
        viewport: const Size(wideWidth, 640),
        state: state,
      );
      final card = find.byKey(const Key('stockpile-sell-card'));
      final cardWidth = tester.getSize(card).width;
      final cardContentWidth = tester
          .getSize(
            find.descendant(of: card, matching: find.byType(LayoutBuilder)),
          )
          .width;
      final pillWidth = tester
          .getSize(find.byKey(const Key('stockpile-sell')))
          .width;
      expect(pillWidth, greaterThan(44));
      expect(tester.takeException(), isNull);

      final frameChromeWidth = wideWidth - cardWidth;
      final cardHorizontalInset = cardWidth - cardContentWidth;
      final inlineWidth = 22 + 6 + (hasKeptTile ? 44 : 0) + 6 + pillWidth;
      final breakpointWidth =
          frameChromeWidth + cardHorizontalInset + inlineWidth;

      await _pumpSheet(
        tester,
        viewport: Size(breakpointWidth - 1, 640),
        state: state,
      );
      expect(tester.takeException(), isNull);
      if (hasKeptTile) {
        final pillRect = tester.getRect(
          find.byKey(const Key('stockpile-sell')),
        );
        final tileRect = tester.getRect(
          find.byKey(const Key('stockpile-kept-gold')),
        );
        expect(tileRect.top, greaterThanOrEqualTo(pillRect.bottom - 0.5));
      }
    }

    await expectProbeStacks(
      _state(cargo: const {MiningSiteId.landingBasin: 150000}),
      hasKeptTile: false,
    );
    await expectProbeStacks(
      _state(
        cargo: const {MiningSiteId.landingBasin: 150000},
        keep: const {ResourceType.gold: 10},
      ),
      hasKeptTile: true,
    );
  });

  testWidgets('kept tile formats whole units without a double round-trip', (
    tester,
  ) async {
    final units = int.parse('9007199259999999');
    var state = _state(keep: const {ResourceType.gold: null});
    final landing = state.sites[MiningSiteId.landingBasin]!;
    state = state.copyWith(
      sites: {
        ...state.sites,
        MiningSiteId.landingBasin: landing.copyWith(
          cargoRemainder: MiningAmount.readRemainder('$units/1'),
        ),
      },
    );
    expect(StockpileSheetView.from(state: state, content: _content).sale.kept, {
      ResourceType.gold: units,
    });
    await _pumpSheet(tester, viewport: const Size(360, 640), state: state);

    await tester.tap(find.byKey(const Key('stockpile-kept-gold')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.text('Gold +9,007,199.25B'), findsOneWidget);
  }, skip: kIsWeb);

  testWidgets('quick values and steps call onSetKeep with the right values', (
    tester,
  ) async {
    final state = _state(stock: const {ResourceType.gold: 250});
    final calls = await _pumpInteractiveSheet(
      tester,
      viewport: const Size(360, 640),
      state: state,
    );
    await tester.tap(find.byKey(const Key('stockpile-row-gold')));
    await tester.pump();

    Future<void> tapKey(String key) async {
      await tester.tap(find.byKey(Key(key)));
      await tester.pump();
    }

    await tapKey('stockpile-keep-500-gold');
    await tapKey('stockpile-keep-1k-gold');
    await tapKey('stockpile-keep-5k-gold');
    await tapKey('stockpile-keep-0-gold');
    await tapKey('stockpile-keep-all-gold');

    final up = find.byKey(const Key('stockpile-keep-up-gold'));
    expect(tester.widget<InkWell>(up).onTap, isNull);
    await tester.tap(up, warnIfMissed: false);
    await tester.pump();

    await tapKey('stockpile-keep-down-gold');
    await tapKey('stockpile-keep-up-gold');
    await tapKey('stockpile-keep-down-gold');
    await tapKey('stockpile-keep-down-gold');
    await tapKey('stockpile-keep-down-gold');

    final downAtZero = find.byKey(const Key('stockpile-keep-down-gold'));
    expect(tester.widget<InkWell>(downAtZero).onTap, isNull);
    await tester.tap(downAtZero, warnIfMissed: false);
    await tester.pump();

    expect(calls, [
      (ResourceType.gold, 500),
      (ResourceType.gold, 1000),
      (ResourceType.gold, 5000),
      (ResourceType.gold, 0),
      (ResourceType.gold, null),
      (ResourceType.gold, 200),
      (ResourceType.gold, 300),
      (ResourceType.gold, 200),
      (ResourceType.gold, 100),
      (ResourceType.gold, 0),
    ]);
  });

  testWidgets('increase keep is disabled when keep + 100 would overflow an '
      'int', (tester) async {
    final maxKeep = kIsWeb
        ? 0x1fffffffffffff
        : int.parse('9223372036854775807');
    final calls = await _pumpInteractiveSheet(
      tester,
      viewport: const Size(360, 640),
      state: _state(
        stock: const {ResourceType.gold: 250},
        keep: {ResourceType.gold: maxKeep - 50},
      ),
    );
    await tester.tap(find.byKey(const Key('stockpile-row-gold')));
    await tester.pump();

    final up = find.byKey(const Key('stockpile-keep-up-gold'));
    expect(tester.widget<InkWell>(up).onTap, isNull);
    await tester.tap(up, warnIfMissed: false);
    await tester.pump();
    expect(calls, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the unit price shows only on the open row', (tester) async {
    final state = _state(
      built: const {MiningSiteId.landingBasin, MiningSiteId.carbonRidge},
      relaunchCount: 1,
    );
    await _pumpSheet(tester, viewport: const Size(360, 640), state: state);

    expect(find.byKey(const Key('stockpile-price-gold')), findsNothing);
    expect(find.byKey(const Key('stockpile-price-coal')), findsNothing);

    await tester.tap(find.byKey(const Key('stockpile-row-gold')));
    await tester.pump();
    expect(find.byKey(const Key('stockpile-price-gold')), findsOneWidget);
    expect(find.byKey(const Key('stockpile-price-coal')), findsNothing);
    expect(
      find.descendant(
        of: find.byKey(const Key('stockpile-price-gold')),
        matching: find.text('+6'),
      ),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const Key('stockpile-row-coal')));
    await tester.pump();
    expect(find.byKey(const Key('stockpile-price-gold')), findsNothing);
    expect(find.byKey(const Key('stockpile-price-coal')), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const Key('stockpile-price-coal')),
        matching: find.text('+4.5'),
      ),
      findsOneWidget,
    );
  });

  testWidgets(
    'large held ALL steps show exact grouped threshold while the closed row '
    'stays compact',
    (tester) async {
      final state = _state(
        stock: const {ResourceType.gold: 1000500},
        keep: const {ResourceType.gold: null},
      );
      final calls = await _pumpInteractiveSheet(
        tester,
        viewport: const Size(360, 640),
        state: state,
      );
      expect(find.byKey(const Key('stockpile-price-gold')), findsNothing);
      expect(
        find.descendant(
          of: find.byKey(const Key('stockpile-keep-pill-gold')),
          matching: find.text('ALL'),
        ),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const Key('stockpile-row-gold')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('stockpile-keep-down-gold')));
      await tester.pump();
      expect(calls.last, (ResourceType.gold, 1000500));
      expect(
        find.descendant(
          of: find.byKey(const Key('stockpile-keep-threshold-gold')),
          matching: find.text('1,000,500'),
        ),
        findsOneWidget,
      );
      expect(find.bySemanticsLabel('1,000,500'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const Key('stockpile-keep-pill-gold')),
          matching: find.text('1.00M'),
        ),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const Key('stockpile-keep-down-gold')));
      await tester.pump();
      expect(calls.last, (ResourceType.gold, 1000400));
      expect(
        find.descendant(
          of: find.byKey(const Key('stockpile-keep-threshold-gold')),
          matching: find.text('1,000,400'),
        ),
        findsOneWidget,
      );
      expect(find.bySemanticsLabel('1,000,400'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const Key('stockpile-keep-pill-gold')),
          matching: find.text('1.00M'),
        ),
        findsOneWidget,
      );

      for (final keep in [1000500, 1000400]) {
        await _pumpSheet(
          tester,
          viewport: const Size(360, 640),
          state: _state(
            stock: const {ResourceType.gold: 1000500},
            keep: {ResourceType.gold: keep},
          ),
        );
        expect(find.byKey(const Key('stockpile-price-gold')), findsNothing);
        expect(
          find.descendant(
            of: find.byKey(const Key('stockpile-keep-pill-gold')),
            matching: find.text('1.00M'),
          ),
          findsOneWidget,
        );
      }
    },
  );

  testWidgets('a busy view disables the sell pill and the open editor', (
    tester,
  ) async {
    await _pumpSheet(
      tester,
      viewport: const Size(360, 640),
      state: _state(cargo: const {MiningSiteId.landingBasin: 10}),
      isBusy: true,
    );

    expect(
      tester.widget<InkWell>(find.byKey(const Key('stockpile-sell'))).onTap,
      isNull,
    );
    await tester.tap(find.byKey(const Key('stockpile-row-gold')));
    await tester.pump();
    for (final key in const [
      'stockpile-keep-down-gold',
      'stockpile-keep-0-gold',
      'stockpile-keep-500-gold',
      'stockpile-keep-1k-gold',
      'stockpile-keep-5k-gold',
      'stockpile-keep-all-gold',
      'stockpile-keep-up-gold',
    ]) {
      expect(
        tester.widget<InkWell>(find.byKey(Key(key))).onTap,
        isNull,
        reason: key,
      );
    }
    expect(find.bySemanticsLabel('Finishing previous action…'), findsOneWidget);
  });

  const editorControlKeys = [
    'stockpile-keep-down',
    'stockpile-keep-0',
    'stockpile-keep-500',
    'stockpile-keep-1k',
    'stockpile-keep-5k',
    'stockpile-keep-all',
    'stockpile-keep-up',
  ];

  Future<void> expectWrappedTouchTargets(WidgetTester tester) async {
    final tails = [for (final base in editorControlKeys) '$base-gold'];
    final tops = {
      for (final key in tails) tester.getRect(find.byKey(Key(key))).top,
    };
    expect(tops.length, greaterThan(1), reason: 'controls wrap to fit');
    for (final key in tails) {
      final control = find.byKey(Key(key));
      expect(control, findsOneWidget, reason: key);
      await Scrollable.ensureVisible(tester.element(control), alignment: .5);
      await tester.pump();
      final size = tester.getSize(control);
      expect(size.width, greaterThanOrEqualTo(44), reason: key);
      expect(size.height, greaterThanOrEqualTo(44), reason: key);
      expect(control.hitTestable(), findsOneWidget, reason: key);
    }
  }

  testWidgets('editor controls keep 44dp touch targets at 320x640', (
    tester,
  ) async {
    await _pumpSheet(
      tester,
      viewport: const Size(320, 640),
      state: _state(stock: const {ResourceType.gold: 250}),
    );
    await tester.tap(find.byKey(const Key('stockpile-row-gold')));
    await tester.pump();

    await expectWrappedTouchTargets(tester);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'editor controls keep 44dp touch targets at 360x640 with horizontal '
    'safe-area insets',
    (tester) async {
      await _pumpSheet(
        tester,
        viewport: const Size(360, 640),
        safeArea: const EdgeInsets.only(left: 24, right: 24),
        state: _state(stock: const {ResourceType.gold: 250}),
      );
      await tester.tap(find.byKey(const Key('stockpile-row-gold')));
      await tester.pump();

      await expectWrappedTouchTargets(tester);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('shows a dashed undiscovered row for remaining resources', (
    tester,
  ) async {
    await _pumpSheet(tester, viewport: const Size(360, 640), state: _state());

    final row = find.byKey(const Key('stockpile-undiscovered'));
    expect(row, findsOneWidget);
    expect(
      find.descendant(of: row, matching: find.text('? +14')),
      findsOneWidget,
    );
    expect(
      tester.widget<CustomPaint>(row).foregroundPainter,
      isA<MiningDashedRoundedBorderPainter>(),
    );
  });

  for (final viewport in const [Size(360, 640), Size(874, 402)]) {
    testWidgets('fits $viewport with every row and control reachable', (
      tester,
    ) async {
      final state = _allResourcesState();
      final view = StockpileSheetView.from(state: state, content: _content);
      expect(view.rows, hasLength(ResourceType.values.length));
      expect(view.undiscoveredCount, 0);
      await _pumpSheet(tester, viewport: viewport, state: state);

      expect(tester.takeException(), isNull);
      expect(find.byKey(const Key('stockpile-undiscovered')), findsNothing);
      expect(find.bySemanticsLabel('Keep'), findsWidgets);
      final sell = find.byKey(const Key('stockpile-sell'));
      final sellSize = tester.getSize(sell);
      expect(sellSize.height, greaterThanOrEqualTo(44));
      expect(sellSize.width, greaterThanOrEqualTo(44));
      final tile = find.byKey(const Key('stockpile-kept-gold'));
      final tileSize = tester.getSize(tile);
      expect(tileSize.height, greaterThanOrEqualTo(44));
      expect(tileSize.width, greaterThanOrEqualTo(44));

      for (final row in view.rows) {
        final rowFinder = find.byKey(Key('stockpile-row-${row.resource.name}'));
        expect(rowFinder, findsOneWidget);
        await Scrollable.ensureVisible(
          tester.element(rowFinder),
          alignment: .5,
        );
        await tester.pump();
        expect(rowFinder.hitTestable(), findsOneWidget);
        expect(tester.getSize(rowFinder).height, greaterThanOrEqualTo(44));
        await tester.tap(rowFinder);
        await tester.pump();

        expect(
          find.byKey(Key('stockpile-price-${row.resource.name}')),
          findsOneWidget,
        );
        final resourceIcon = find.byKey(
          Key('stockpile-resource-${row.resource.name}'),
        );
        expect(resourceIcon, findsOneWidget);
        expect(
          find.descendant(
            of: resourceIcon,
            matching: find.byWidgetPredicate(
              (widget) =>
                  (widget is Icon && widget.semanticLabel == row.name) ||
                  (widget is Image && widget.semanticLabel == row.name),
            ),
          ),
          findsOneWidget,
          reason: row.name,
        );
        for (final key in [
          'stockpile-keep-down-${row.resource.name}',
          'stockpile-keep-0-${row.resource.name}',
          'stockpile-keep-500-${row.resource.name}',
          'stockpile-keep-1k-${row.resource.name}',
          'stockpile-keep-5k-${row.resource.name}',
          'stockpile-keep-all-${row.resource.name}',
          'stockpile-keep-up-${row.resource.name}',
        ]) {
          final control = find.byKey(Key(key));
          expect(control, findsOneWidget);
          await Scrollable.ensureVisible(
            tester.element(control),
            alignment: .5,
          );
          await tester.pump();
          final size = tester.getSize(control);
          expect(size.height, greaterThanOrEqualTo(44), reason: key);
          expect(size.width, greaterThanOrEqualTo(44), reason: key);
          expect(control.hitTestable(), findsOneWidget, reason: key);
        }
        expect(tester.takeException(), isNull, reason: row.name);
      }
    });
  }
}
