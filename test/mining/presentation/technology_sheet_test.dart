import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:horologium/mining/mining_content.dart';
import 'package:horologium/mining/mining_progression_views.dart';
import 'package:horologium/mining/mining_state.dart';
import 'package:horologium/mining/presentation/mining_visuals.dart';
import 'package:horologium/mining/presentation/technology_sheet.dart';

import '../../support/test_fonts.dart';

const _viewports = [
  Size(360, 640),
  Size(402, 874),
  Size(430, 932),
  Size(874, 402),
];

TechnologySheetView _view() => const TechnologySheetView(
  tracks: [
    TechnologyTrackView(
      track: TechnologyTrack.extraction,
      name: 'Extraction',
      level: 0,
      currentEffect: 'Mining rate ×1.00',
      nextEffect: 'Mining rate ×1.10',
      cost: 300,
      gateSiteName: 'Landing Basin',
      gateUnlockLabel: 'Landing Basin',
      isGateSatisfied: true,
      isAffordable: true,
      isMaxLevel: false,
      disabledReason: null,
    ),
    TechnologyTrackView(
      track: TechnologyTrack.logistics,
      name: 'Logistics',
      level: 0,
      currentEffect: 'Storage ×1.00 · fills in 2h 00m at T1',
      nextEffect: 'Storage ×1.15 · fills in 2h 18m at T1',
      cost: 300,
      gateSiteName: 'Landing Basin',
      gateUnlockLabel: 'Landing Basin',
      isGateSatisfied: false,
      isAffordable: true,
      isMaxLevel: false,
      disabledReason: 'Unlock the Landing Basin site first.',
    ),
    TechnologyTrackView(
      track: TechnologyTrack.surveying,
      name: 'Surveying',
      level: 5,
      currentEffect: 'No site or frontier at this level',
      nextEffect: null,
      cost: null,
      gateSiteName: null,
      gateUnlockLabel: null,
      isGateSatisfied: true,
      isAffordable: true,
      isMaxLevel: true,
      disabledReason: 'Technology is at max level.',
    ),
  ],
);

Future<void> _pumpSheet(
  WidgetTester tester,
  Size viewport, {
  TechnologyTrack? initialTrack,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = viewport;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });

  await tester.pumpWidget(
    _app(
      Scaffold(
        body: TechnologySheet(
          view: _view(),
          onPurchase: (_) {},
          initialTrack: initialTrack,
        ),
      ),
    ),
  );
  await tester.pump();
}

String _trackDisplayName(TechnologyTrack track) => switch (track) {
  TechnologyTrack.extraction => 'Extraction',
  TechnologyTrack.logistics => 'Logistics',
  TechnologyTrack.surveying => 'Surveying',
};

/// Production typography: the inherited text styles only use Orbitron when
/// the theme selects it, so loading the font alone is not enough.
MaterialApp _app(Widget home) => MaterialApp(
  theme: ThemeData(brightness: Brightness.dark, fontFamily: 'Orbitron'),
  home: home,
);

void main() {
  // Real Orbitron metrics on VM and Chrome: the test font's square glyphs
  // understate line height, hiding label collision and footer clipping on the
  // small viewports.
  setUpAll(loadProductionTestFonts);
  tearDownAll(restoreProductionFontsInWebTests);

  testWidgets('the viewport harness inherits production Orbitron typography', (
    tester,
  ) async {
    await _pumpSheet(tester, const Size(360, 640));

    final title = tester.widget<RichText>(
      find.descendant(
        of: find.text('Technology'),
        matching: find.byType(RichText),
      ),
    );
    expect((title.text as TextSpan).style?.fontFamily, 'Orbitron');
  });

  testWidgets('a planet-locked starter-site gate names the planet', (
    tester,
  ) async {
    final state = MiningSave.initial(
      nowUtc: DateTime.utc(2026, 8, 18),
    ).copyWith(technology: const TechnologyLevels(extraction: 3));
    final view = TechnologySheetView.from(
      state: state,
      content: MiningContentRegistry.stellarMining(),
    );

    await tester.pumpWidget(
      _app(
        Scaffold(
          body: TechnologySheet(view: view, onPurchase: (_) {}),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('Unlock Lunar Frontier'), findsOneWidget);
    expect(find.text('Unlock Frozen Basin'), findsNothing);
  });

  for (final viewport in _viewports) {
    testWidgets('renders track affordances from the view at $viewport', (
      tester,
    ) async {
      await _pumpSheet(tester, viewport);

      expect(find.byKey(const Key('mining-technology-sheet')), findsOneWidget);
      expect(
        find.byKey(const Key('technology-node-extraction-1')),
        findsOneWidget,
      );
      if (viewport.width > viewport.height) {
        expect(
          tester.getRect(find.byKey(const Key('technology-root'))).right,
          lessThan(
            tester
                .getRect(find.byKey(const Key('technology-node-extraction-1')))
                .left,
          ),
        );
        expect(
          tester.getSize(find.byKey(const Key('technology-tree'))),
          const Size(482, 196),
        );
      }
      expect(find.text('×1.00'), findsOneWidget);
      expect(find.text('×1.10'), findsOneWidget);
      await tester.tap(find.byKey(const Key('technology-track-logistics')));
      await tester.pump();
      expect(find.text('Unlock Landing Basin'), findsOneWidget);
      await tester.tap(find.byKey(const Key('technology-track-surveying')));
      await tester.pump();
      expect(find.text('No site or frontier at this level'), findsOneWidget);
      expect(find.text('Max Level'), findsOneWidget);

      expect(tester.takeException(), isNull);
    });

    testWidgets('purchase buttons meet the 48px minimum at $viewport', (
      tester,
    ) async {
      await _pumpSheet(tester, viewport);

      for (final track in TechnologyTrack.values) {
        await tester.ensureVisible(
          find.byKey(Key('technology-track-${track.name}')),
        );
        await tester.tap(find.byKey(Key('technology-track-${track.name}')));
        await tester.pump();
        final size = tester.getSize(
          find.byKey(Key('mining-technology-buy-${track.name}')),
        );
        expect(size.height, greaterThanOrEqualTo(48));
        expect(size.width, greaterThanOrEqualTo(48));
      }
    });
  }

  for (final viewport in const [
    Size(360, 640),
    Size(390, 844),
    Size(874, 402),
  ]) {
    testWidgets('pins the selected track details and buy action at $viewport', (
      tester,
    ) async {
      await _pumpSheet(tester, viewport);

      final body = find.byKey(const Key('mining-sheet-body'));
      final footer = find.byKey(const Key('mining-sheet-pinned-footer'));
      expect(body, findsOneWidget);
      expect(footer, findsOneWidget);
      // Scroll viewport and fixed footer never share pixels.
      expect(
        tester.getRect(body).bottom,
        lessThanOrEqualTo(tester.getRect(footer).top),
      );

      final buy = find.byKey(const Key('mining-technology-buy-extraction'));
      expect(buy.hitTestable(), findsOneWidget);
      final buyRect = tester.getRect(buy);
      expect(buyRect.top, greaterThanOrEqualTo(0));
      expect(buyRect.bottom, lessThanOrEqualTo(viewport.height));

      // Scrolling the level nodes leaves the details and action pinned.
      final footerBefore = tester.getRect(footer);
      await tester.drag(
        viewport.width > viewport.height
            ? find.descendant(
                of: body,
                matching: find.byType(SingleChildScrollView),
              )
            : body,
        viewport.width > viewport.height
            ? const Offset(-120, 0)
            : const Offset(0, -140),
      );
      await tester.pump();
      expect(tester.getRect(footer), footerBefore);
      expect(buy.hitTestable(), findsOneWidget);

      // Switching tracks re-targets the pinned details and action.
      await tester.ensureVisible(
        find.byKey(const Key('technology-track-logistics')),
      );
      await tester.tap(find.byKey(const Key('technology-track-logistics')));
      await tester.pump();
      final logistics = find.byKey(
        const Key('mining-technology-buy-logistics'),
      );
      expect(logistics.hitTestable(), findsOneWidget);
      expect(find.text('Unlock Landing Basin'), findsOneWidget);
      expect(
        tester.getRect(logistics).bottom,
        lessThanOrEqualTo(viewport.height),
      );
      await tester.ensureVisible(
        find.byKey(const Key('technology-track-surveying')),
      );
      await tester.tap(find.byKey(const Key('technology-track-surveying')));
      await tester.pump();
      expect(
        find.byKey(const Key('mining-technology-buy-surveying')).hitTestable(),
        findsOneWidget,
      );
      expect(find.text('Max Level'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  for (final scale in const [1.0, 1.3]) {
    testWidgets(
      'portrait track labels keep a visible gap above their first node at '
      '360x640 and text scale $scale',
      (tester) async {
        const viewport = Size(360, 640);
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = viewport;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        await tester.pumpWidget(
          _app(
            MediaQuery(
              data: MediaQueryData(
                size: viewport,
                textScaler: TextScaler.linear(scale),
              ),
              child: Scaffold(
                body: TechnologySheet(view: _view(), onPurchase: (_) {}),
              ),
            ),
          ),
        );
        await tester.pump();

        final tree = tester.getRect(find.byKey(const Key('technology-tree')));
        for (final track in TechnologyTrack.values) {
          final label = tester.getRect(
            find.text(_trackDisplayName(track).toUpperCase()),
          );
          expect(label.left, greaterThanOrEqualTo(0));
          expect(label.right, lessThanOrEqualTo(viewport.width));
          // Portrait stacks run 5→1 top to bottom, so the first node under
          // the label is level 5 (top 55); level 1 sits at the bottom (343).
          final firstNode = tester.getRect(
            find.byKey(Key('technology-node-${track.name}-5')),
          );
          // Portrait node tops are 55, 127, 199, 271, 343 (step * 72 + 55)
          // with the shared 58 node height, so the label column (icon 28 +
          // 5 gap + scaled label) clears the first hex by a positive gap.
          expect(
            firstNode.top - label.bottom,
            greaterThan(0),
            reason:
                '${track.name} label must clear its first node with a visible '
                'gap at text scale $scale',
          );

          // Nodes step down 72 per level from the top, so every painter link
          // spans the 14 px gap between one node's bottom and the next node's
          // top; the last node bottom stays 401 and the root 427. Rects are
          // converted back to layout bounds because the highlighted next node
          // paints 1.12x scaled about its invariant center.
          double layoutTop(Key key) {
            final rect = tester.getRect(find.byKey(key));
            final layoutHeight = tester.getSize(find.byKey(key)).height;
            return rect.center.dy - tree.top - layoutHeight / 2;
          }

          final tops = [
            for (var step = 0; step < 5; step++)
              layoutTop(Key('technology-node-${track.name}-${5 - step}')),
          ];
          expect(tops, [55, 127, 199, 271, 343]);
          for (var step = 0; step < 4; step++) {
            expect(
              tops[step + 1] - (tops[step] + 58),
              14,
              reason: 'link gap between level ${5 - step} and ${4 - step}',
            );
          }
          expect(tops.last + 58, 401);
        }
        // Neighbouring labels keep a gap too, so a wide label never runs
        // into the next column's name.
        final labels = [
          for (final track in TechnologyTrack.values)
            tester.getRect(find.text(_trackDisplayName(track).toUpperCase())),
        ];
        for (var index = 0; index + 1 < labels.length; index++) {
          expect(
            labels[index + 1].left - labels[index].right,
            greaterThan(0),
            reason: 'label $index must clear label ${index + 1} at $scale',
          );
        }
        final root = tester.getRect(find.byKey(const Key('technology-root')));
        expect(root.top - tree.top, 427);
        expect(tester.takeException(), isNull);
      },
    );
  }

  for (final viewport in const [
    Size(360, 640),
    Size(390, 844),
    Size(874, 402),
  ]) {
    for (final scale in const [1.0, 1.3]) {
      testWidgets(
        'the Extraction card warns that faster rigs run mines dry sooner at '
        '$viewport and text scale $scale',
        (tester) async {
          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = viewport;
          addTearDown(() {
            tester.view.resetPhysicalSize();
            tester.view.resetDevicePixelRatio();
          });
          await tester.pumpWidget(
            _app(
              MediaQuery(
                data: MediaQueryData(
                  size: viewport,
                  textScaler: TextScaler.linear(scale),
                ),
                child: Scaffold(
                  body: TechnologySheet(view: _view(), onPurchase: (_) {}),
                ),
              ),
            ),
          );
          await tester.pump();

          final copy = find.byKey(const Key('technology-extraction-tradeoff'));
          expect(copy, findsOneWidget);
          expect(
            tester.widget<Text>(copy).data,
            'Faster rigs also run mines dry sooner.',
          );

          // The extra line stays inside the pinned footer, beside the buy
          // action, and never pushes the action off the viewport.
          final footer = tester.getRect(
            find.byKey(const Key('mining-sheet-pinned-footer')),
          );
          final text = tester.getRect(copy);
          final buy = tester.getRect(
            find.byKey(const Key('mining-technology-buy-extraction')),
          );
          expect(footer.contains(text.topLeft), isTrue);
          expect(footer.contains(text.bottomRight), isTrue);
          expect(text.right, lessThanOrEqualTo(buy.left));
          expect(buy.bottom, lessThanOrEqualTo(viewport.height));
          expect(
            tester.getRect(find.byKey(const Key('mining-sheet-body'))).bottom,
            lessThanOrEqualTo(footer.top),
          );
          expect(tester.takeException(), isNull);

          // Only the Extraction card carries the trade-off.
          await tester.ensureVisible(
            find.byKey(const Key('technology-track-logistics')),
          );
          await tester.tap(find.byKey(const Key('technology-track-logistics')));
          await tester.pump();
          expect(copy, findsNothing);
        },
      );
    }
  }

  testWidgets('the pinned buy action updates cost and level after a purchase', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 640);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final live = ValueNotifier<TechnologySheetView>(_view());
    addTearDown(live.dispose);
    await tester.pumpWidget(
      _app(
        Scaffold(
          body: ValueListenableBuilder<TechnologySheetView>(
            valueListenable: live,
            builder: (context, view, _) => TechnologySheet(
              view: view,
              onPurchase: (_) => live.value = _purchasedView(),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('300'), findsOneWidget);
    final buy = find.byKey(const Key('mining-technology-buy-extraction'));
    expect(buy.hitTestable(), findsOneWidget);

    await tester.tap(buy);
    await tester.pump();

    expect(find.text('700'), findsOneWidget);
    final ownedNode = tester.widget<Semantics>(
      find
          .descendant(
            of: find.byKey(const Key('technology-node-extraction-1')),
            matching: find.byType(Semantics),
          )
          .first,
    );
    expect(ownedNode.properties.label, 'Extraction level 1, owned');
    expect(buy.hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('portrait upgrade action fits without scrolling', (tester) async {
    await _pumpSheet(tester, const Size(402, 874));
    final action = find.byKey(const Key('mining-technology-buy-extraction'));
    expect(action.hitTestable(), findsOneWidget);
    final root = find.byKey(const Key('technology-root'));
    expect(root, findsOneWidget);
    expect(
      tester.getRect(root).top,
      greaterThan(
        tester
            .getRect(find.byKey(const Key('technology-node-extraction-1')))
            .bottom,
      ),
    );
    expect(
      tester.getRect(action).top,
      greaterThan(tester.getRect(root).bottom),
    );
    expect(tester.getRect(action).bottom, lessThanOrEqualTo(874));
  });

  testWidgets('landscape track selectors expose their name as semantics', (
    tester,
  ) async {
    // In landscape the visible track-name Text is omitted and the icon has no
    // semantic label, so the track selector must contribute its name through
    // the wrapping Semantics node for screen readers.
    await _pumpSheet(tester, const Size(874, 402));

    for (final track in TechnologyTrack.values) {
      expect(find.bySemanticsLabel(_trackDisplayName(track)), findsOneWidget);
    }

    // Selection toggles the `selected` flag on the named node.
    await tester.tap(find.byKey(const Key('technology-track-logistics')));
    await tester.pump();
    final logistics = tester.widget<Semantics>(
      find
          .ancestor(
            of: find.byKey(const Key('technology-track-logistics')),
            matching: find.byType(Semantics),
          )
          .first,
    );
    expect(logistics.properties.selected, isTrue);
    expect(logistics.properties.label, 'Logistics');
  });

  testWidgets(
    'narrow landscape header keeps its trailing hint inside the panel',
    (tester) async {
      await _pumpSheet(tester, const Size(640, 360));

      expect(find.byKey(const Key('mining-sheet-panel')), findsOneWidget);
      expect(find.text('gate site, then cash · max LV 5'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  for (final scale in const [1.1, 1.2]) {
    testWidgets('narrow landscape title is not clipped at text scale $scale', (
      tester,
    ) async {
      const viewport = Size(640, 360);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = viewport;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(
        _app(
          MediaQuery(
            data: MediaQueryData(
              size: viewport,
              textScaler: TextScaler.linear(scale),
            ),
            child: Scaffold(
              body: TechnologySheet(view: _view(), onPurchase: (_) {}),
            ),
          ),
        ),
      );
      await tester.pump();

      final panel = tester.getRect(find.byKey(const Key('mining-sheet-panel')));
      final title = tester.getRect(find.text('Technology'));
      expect(panel.contains(title.topLeft), isTrue);
      expect(panel.contains(title.bottomRight - const Offset(1, 1)), isTrue);
      // One 21sp line is under 30dp at scale 1.2; two wrapped lines exceed
      // the old 46dp header and clip the title.
      expect(title.height, lessThan(36));
      expect(find.text('gate site, then cash · max LV 5'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('enabled purchase buttons fire the callback with the track', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 640);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final purchases = <TechnologyTrack>[];
    Future<void> openSheet() async {
      await tester.pumpWidget(
        _app(
          Scaffold(
            body: Builder(
              builder: (context) => Center(
                child: ElevatedButton(
                  onPressed: () => showModalBottomSheet<void>(
                    context: context,
                    isScrollControlled: true,
                    backgroundColor: Colors.transparent,
                    builder: (_) => TechnologySheet(
                      view: _view(),
                      onPurchase: purchases.add,
                    ),
                  ),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
    }

    await openSheet();

    await tester.ensureVisible(
      find.byKey(const Key('mining-technology-buy-extraction')),
    );
    await tester.tap(find.byKey(const Key('mining-technology-buy-extraction')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(purchases, [TechnologyTrack.extraction]);
    expect(find.byKey(const Key('mining-technology-sheet')), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('Close Technology'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const Key('mining-technology-sheet')), findsNothing);

    // Gated and max-level tracks stay inert.
    await openSheet();
    await tester.tap(find.byKey(const Key('technology-track-logistics')));
    await tester.pump();
    final logistics = tester.widget<ElevatedButton>(
      find.descendant(
        of: find.byKey(const Key('mining-technology-buy-logistics')),
        matching: find.byType(ElevatedButton),
      ),
    );
    expect(logistics.onPressed, isNull);
    await tester.tap(find.byKey(const Key('technology-track-surveying')));
    await tester.pump();
    final surveying = tester.widget<ElevatedButton>(
      find.descendant(
        of: find.byKey(const Key('mining-technology-buy-surveying')),
        matching: find.byType(ElevatedButton),
      ),
    );
    expect(surveying.onPressed, isNull);
    expect(find.text('Max Level'), findsOneWidget);
  });

  testWidgets('tapping a level node selects its track and reports the change', (
    tester,
  ) async {
    var selectionCalls = 0;
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(402, 874);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    await tester.pumpWidget(
      _app(
        Scaffold(
          body: TechnologySheet(
            view: _view(),
            onPurchase: (_) {},
            onSelectionChanged: () => selectionCalls++,
          ),
        ),
      ),
    );
    await tester.pump();

    await tester.tap(find.byKey(const Key('technology-node-logistics-1')));
    await tester.pump();
    expect(selectionCalls, 1);
    expect(find.text('Unlock Landing Basin'), findsOneWidget);

    // Re-tapping a node on the already-selected track stays quiet.
    await tester.tap(find.byKey(const Key('technology-node-logistics-2')));
    await tester.pump();
    expect(selectionCalls, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'purchase buttons fall back to a cash icon without the asset',
    (tester) async {
      await tester.pumpWidget(
        _app(
          DefaultAssetBundle(
            bundle: _MissingCashIconBundle(),
            child: Scaffold(
              body: TechnologySheet(view: _highCostView(), onPurchase: (_) {}),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byIcon(Icons.paid), findsWidgets);
    },
    // A failing asset bundle needs the VM image path; web loads images by URL
    // and never asks the bundle.
    skip: kIsWeb,
  );

  testWidgets('initialTrack selects its track once', (tester) async {
    await _pumpSheet(
      tester,
      const Size(360, 640),
      initialTrack: TechnologyTrack.surveying,
    );

    expect(
      find.byKey(const Key('mining-technology-buy-surveying')),
      findsOneWidget,
    );
    expect(find.text('No site or frontier at this level'), findsOneWidget);
    expect(
      find.byKey(const Key('mining-technology-buy-extraction')),
      findsNothing,
    );

    await tester.tap(find.byKey(const Key('technology-track-logistics')));
    await tester.pump();
    expect(find.text('Unlock Landing Basin'), findsOneWidget);
  });

  testWidgets('keeps its selected track when the view updates live', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 640);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final live = ValueNotifier<TechnologySheetView>(_view());
    addTearDown(live.dispose);
    await tester.pumpWidget(
      _app(
        Scaffold(
          body: ValueListenableBuilder<TechnologySheetView>(
            valueListenable: live,
            builder: (context, view, _) =>
                TechnologySheet(view: view, onPurchase: (_) {}),
          ),
        ),
      ),
    );
    await tester.pump();

    await tester.tap(find.byKey(const Key('technology-track-logistics')));
    await tester.pump();
    expect(find.text('Unlock Landing Basin'), findsOneWidget);

    live.value = TechnologySheetView(
      tracks: [
        _view().tracks.first,
        const TechnologyTrackView(
          track: TechnologyTrack.logistics,
          name: 'Logistics',
          level: 1,
          currentEffect: 'Storage ×1.15 · fills in 2h 18m at T1',
          nextEffect: 'Storage ×1.30 · fills in 2h 35m at T1',
          cost: 700,
          gateSiteName: 'Carbon Ridge',
          gateUnlockLabel: 'Carbon Ridge',
          isGateSatisfied: true,
          isAffordable: true,
          isMaxLevel: false,
          disabledReason: null,
        ),
        _view().tracks.last,
      ],
    );
    await tester.pump();

    expect(
      find.byKey(const Key('mining-technology-buy-logistics')),
      findsOneWidget,
    );
    expect(find.text('Storage ×1.15 · fills in 2h 18m at T1'), findsOneWidget);
    expect(
      find.text('Next: Storage ×1.30 · fills in 2h 35m at T1'),
      findsOneWidget,
    );
    expect(find.text('Carbon Ridge'), findsOneWidget);
    expect(
      find.byKey(const Key('mining-technology-buy-extraction')),
      findsNothing,
    );
    expect(find.text('×1.00'), findsNothing);
  });

  testWidgets('a 750,000 cost fits the landscape button at text scale 1.3', (
    tester,
  ) async {
    const viewport = Size(874, 402);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = viewport;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      _app(
        MediaQuery(
          data: const MediaQueryData(
            size: viewport,
            textScaler: TextScaler.linear(1.3),
          ),
          child: Scaffold(
            body: TechnologySheet(view: _highCostView(), onPurchase: (_) {}),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('750,000'), findsWidgets);
    expect(tester.takeException(), isNull);
  });
}

TechnologySheetView _purchasedView() => TechnologySheetView(
  tracks: [
    const TechnologyTrackView(
      track: TechnologyTrack.extraction,
      name: 'Extraction',
      level: 1,
      currentEffect: 'Mining rate ×1.10',
      nextEffect: 'Mining rate ×1.21',
      cost: 700,
      gateSiteName: 'Landing Basin',
      gateUnlockLabel: 'Landing Basin',
      isGateSatisfied: true,
      isAffordable: true,
      isMaxLevel: false,
      disabledReason: null,
    ),
    _view().tracks[1],
    _view().tracks[2],
  ],
);

TechnologySheetView _highCostView() => TechnologySheetView(
  tracks: [
    for (final track in TechnologyTrack.values)
      TechnologyTrackView(
        track: track,
        name: _trackDisplayName(track),
        level: 4,
        currentEffect: 'Level 4',
        nextEffect: 'Level 5',
        cost: 750000,
        gateSiteName: null,
        gateUnlockLabel: null,
        isGateSatisfied: true,
        isAffordable: true,
        isMaxLevel: false,
        disabledReason: null,
      ),
  ],
);

class _MissingCashIconBundle extends CachingAssetBundle {
  @override
  Future<ByteData> load(String key) async {
    if (key == MiningVisuals.cashIcon) throw FlutterError('Missing $key');
    return rootBundle.load(key);
  }
}
