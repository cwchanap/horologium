import 'dart:async';
import 'dart:ui' show Tristate;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:horologium/mining/mining_content.dart';
import 'package:horologium/mining/mining_state.dart';
import 'package:horologium/mining/next_goal_view.dart';
import 'package:horologium/mining/presentation/mining_navigation.dart';
import 'package:horologium/mining/presentation/mining_site_controls.dart';
import 'package:horologium/mining/presentation/mining_visuals.dart';
import 'package:horologium/mining/presentation/world_map_screen.dart';
import 'package:horologium/mining/site_deck_view.dart';

import '../../support/mining_grid_fixtures.dart';
import '../../support/test_fonts.dart';

final _start = DateTime.utc(2026, 8, 26, 12);
final _content = MiningContentRegistry.stellarMining();

/// Landing Basin's authored Motherlode cell: one T1 rig there holds 3,600
/// capacity, so storing 3,600 makes the pin cargo-full.
final _motherlodeCell = () {
  final site = _content.site(MiningSiteId.landingBasin);
  return site.perimeterCellsByDeposit[site.deposits.last]!.first;
}();

SiteProgress _fullLandingBasin() => _progress(
  stage: MiningSiteStage.built,
  commissioned: true,
  storedAmount: 3600,
  mines: openMotherlodeHistory(_content.site(MiningSiteId.landingBasin)),
  rigs: [MiningRigPlacement(tier: RigTier.t1, cell: _motherlodeCell)],
);

MiningSave _stateWith({
  int? cash,
  TechnologyLevels? technology,
  Map<MiningSiteId, SiteProgress>? sites,
  Set<MiningPlanetId>? unlockedPlanetIds,
  MiningPlanetId? activePlanetId,
}) {
  final initial = MiningSave.initial(nowUtc: _start);
  return initial.copyWith(
    cash: cash,
    technology: technology,
    unlockedPlanetIds: unlockedPlanetIds,
    activePlanetId: activePlanetId,
    sites: sites == null ? null : {...initial.sites, ...sites},
  );
}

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

SiteDeckView _deckView(MiningSave state, {bool isBusy = false}) =>
    SiteDeckView.from(state: state, content: _content, isBusy: isBusy);

MiningNextGoalView _goalFor(MiningSave state) => MiningNextGoalView.from(
  state: state,
  content: _content,
  sellableValue: _deckView(state).sale.projectedValue,
);

const _surveyCarbonGoal = MiningNextGoalView(
  kind: MiningGoalKind.surveySite,
  title: 'Survey Carbon Ridge',
  detail: 'Survey it next.',
  target: MiningGoalTarget.siteStep(MiningSiteId.carbonRidge),
  cash: 100,
  cashCost: 40,
);

/// A goal whose site step names Granite Crater, the southern pin a narrow
/// landscape window must scroll into the slot-clear band.
const _graniteGoal = MiningNextGoalView(
  kind: MiningGoalKind.surveySite,
  title: 'Survey Granite Crater',
  detail: 'Survey it next.',
  target: MiningGoalTarget.siteStep(MiningSiteId.graniteCrater),
  cash: 100,
);

/// A goal whose target the map cannot consume itself: only the caller's
/// `onGoalSelected` can act on it.
const _mineLandingGoal = MiningNextGoalView(
  kind: MiningGoalKind.commissionSite,
  title: 'Reach the Landing Basin Motherlode',
  detail: 'Deploy a rig on the Motherlode.',
  target: MiningGoalTarget.mineSite(MiningSiteId.landingBasin),
  cash: 100,
);

class _MissingMapBundle extends CachingAssetBundle {
  @override
  Future<ByteData> load(String key) {
    if (key == 'assets/images/mining/maps/earth.png') {
      return Future.error(FlutterError('Missing $key'));
    }
    return rootBundle.load(key);
  }
}

/// Holds the Earth art's bytes once [arm]ed until [release], so a test can
/// keep a replacement decode in flight.
class _GatedEarthBundle extends CachingAssetBundle {
  static const _earthKey = 'assets/images/mining/maps/earth.png';

  final Completer<void> _gate = Completer<void>();
  var _armed = false;

  void arm() => _armed = true;

  void release() => _gate.complete();

  @override
  Future<ByteData> load(String key) async {
    if (_armed && key == _earthKey) await _gate.future;
    return rootBundle.load(key);
  }
}

Future<void> _pumpMap(
  WidgetTester tester, {
  required SiteDeckView view,
  Size size = const Size(360, 640),
  EdgeInsets padding = EdgeInsets.zero,
  double textScale = 1,
  double devicePixelRatio = 1,
  AssetBundle? assetBundle,
  List<MiningSiteId>? entered,
  List<MiningSiteId>? surveyed,
  List<MiningSiteId>? built,
  List<Object?>? shownDeck,
  List<MiningNavigationDestination>? destinations,
  MiningNextGoalView? nextGoal,
  List<MiningGoalTarget>? goals,
  MiningSiteId? initialSiteId,
  bool reducedMotion = false,
}) async {
  // The view takes physical units; scaling both by the ratio keeps the
  // logical size and padding the caller asked for.
  tester.view.devicePixelRatio = devicePixelRatio;
  tester.view.physicalSize = Size(
    size.width * devicePixelRatio,
    size.height * devicePixelRatio,
  );
  tester.view.padding = FakeViewPadding(
    left: padding.left * devicePixelRatio,
    top: padding.top * devicePixelRatio,
    right: padding.right * devicePixelRatio,
    bottom: padding.bottom * devicePixelRatio,
  );
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
    tester.view.resetPadding();
  });
  Widget home = WorldMapScreen(
    view: view,
    cash: 100,
    onEnterSite: (id) => entered?.add(id),
    onSurveySite: (id) => surveyed?.add(id),
    onBuildSite: (id) => built?.add(id),
    onSellCargo: () {},
    onShowSiteDeck: () => shownDeck?.add(null),
    onDestinationSelected: (d) => destinations?.add(d),
    nextGoal: nextGoal,
    onGoalSelected: goals?.add,
    initialSiteId: initialSiteId,
    reducedMotion: reducedMotion,
  );
  if (assetBundle != null) {
    home = DefaultAssetBundle(bundle: assetBundle, child: home);
  }
  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData(brightness: Brightness.dark, fontFamily: 'Orbitron'),
      home: home,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
    ),
  );
  await tester.pump();
}

/// The fresh Homeworld save: Landing Basin built, Carbon Ridge prospect,
/// Granite Crater locked behind it.
SiteDeckView _freshDeck({int cash = 100, bool isBusy = false}) =>
    _deckView(_stateWith(cash: cash), isBusy: isBusy);

Rect _rect(WidgetTester tester, Key key) => tester.getRect(find.byKey(key));

String _sheetName(WidgetTester tester) =>
    tester.widget<Text>(find.byKey(const Key('world-map-sheet-name'))).data!;

/// How many of [paragraph]'s characters actually paint: an ellipsized
/// line drops the overflowed glyphs from layout, so per-character
/// selection boxes exist only for the visible prefix.
int _paintedChars(RenderParagraph paragraph) {
  final text = paragraph.text.toPlainText();
  var painted = 0;
  for (var i = 0; i < text.length; i++) {
    if (paragraph
        .getBoxesForSelection(TextSelection(baseOffset: i, extentOffset: i + 1))
        .isNotEmpty) {
      painted++;
    }
  }
  return painted;
}

double _scrollOffset(WidgetTester tester) =>
    tester.state<ScrollableState>(find.byType(Scrollable)).position.pixels;

/// Lets the map art's real async decode finish — the same precache the
/// golden harness uses — then repaints the frame carrying it.
Future<void> _settleMapImage(WidgetTester tester) async {
  await tester.runAsync(() async {
    final element = tester.element(find.byKey(const Key('world-map-image')));
    final image = tester.widget<Image>(
      find.byKey(const Key('world-map-image')),
    );
    await precacheImage(image.image, element);
  });
  await tester.pump();
}

/// The decoded frame's pixel size for the map image's current provider —
/// evidence of what the codec produced, not just the requested key. The
/// cached ui.Image is owned by the image cache and the render object, so
/// it is deliberately not disposed here.
Future<Size> _decodedMapImageSize(WidgetTester tester) async {
  final provider = tester
      .widget<Image>(find.byKey(const Key('world-map-image')))
      .image;
  final element = tester.element(find.byKey(const Key('world-map-image')));
  final size = await tester.runAsync(() async {
    final stream = provider.resolve(createLocalImageConfiguration(element));
    final completer = Completer<ImageInfo>();
    late ImageStreamListener listener;
    listener = ImageStreamListener((info, _) {
      stream.removeListener(listener);
      completer.complete(info);
    }, onError: (error, stack) => completer.completeError(error, stack));
    stream.addListener(listener);
    final info = await completer.future;
    final decoded = Size(
      info.image.width.toDouble(),
      info.image.height.toDouble(),
    );
    // The stream hands each listener a cloned ImageInfo it owns.
    info.dispose();
    return decoded;
  });
  // runAsync reports null only when the test is already torn down.
  return size!;
}

void main() {
  // Real Orbitron metrics keep the chrome checks honest at 1.3 text scale.
  setUpAll(loadProductionTestFonts);
  tearDownAll(restoreProductionFontsInWebTests);

  group('chrome geometry', () {
    for (final (size, padding) in [
      (const Size(360, 640), const EdgeInsets.only(top: 24)),
      (const Size(390, 844), const EdgeInsets.only(top: 47, bottom: 34)),
      (const Size(430, 932), const EdgeInsets.only(top: 59, bottom: 34)),
      (
        const Size(874, 402),
        const EdgeInsets.only(left: 59, right: 59, bottom: 21),
      ),
    ]) {
      for (final textScale in [1.0, 1.3]) {
        testWidgets('header, map, slot and navigation never overlap at '
            '${size.width}x${size.height} scale $textScale', (tester) async {
          await _pumpMap(
            tester,
            view: _freshDeck(),
            size: size,
            padding: padding,
            textScale: textScale,
            nextGoal: _goalFor(_stateWith(cash: 100)),
          );
          expect(tester.takeException(), isNull);

          final landscape = size.width > size.height;
          final canvas = _rect(tester, const Key('world-map-canvas'));
          final slot = _rect(tester, const Key('world-map-next-goal'));
          final nav = _rect(tester, const Key('mining-bottom-navigation'));

          expect(canvas.left, greaterThanOrEqualTo(padding.left - .01));
          expect(
            canvas.right,
            lessThanOrEqualTo(size.width - padding.right + .01),
          );
          expect(canvas.top, greaterThanOrEqualTo(padding.top - .01));
          // Portrait's slot ends the map; in landscape the slot docks over
          // the map's bottom-left corner, so the painted window may reach
          // the navigation but never the safe edge.
          expect(
            canvas.bottom,
            lessThanOrEqualTo((landscape ? nav.top : slot.top) + .01),
          );
          expect(slot.bottom, lessThanOrEqualTo(nav.top + .01));
          expect(
            nav.bottom,
            lessThanOrEqualTo(size.height - padding.bottom + .01),
          );

          if (landscape) {
            final hud = _rect(tester, const Key('mining-hud'));
            expect(hud.bottom, lessThanOrEqualTo(canvas.top + .01));
            expect(slot.left, greaterThanOrEqualTo(padding.left - .01));
            expect(slot.width, greaterThanOrEqualTo(220 - .01));
            expect(slot.width, lessThanOrEqualTo(300 + .01));
          } else {
            // The gauge shrinks to 58 and Sell slides under it for the
            // toggle; every header control still clears the map.
            final gauge = _rect(tester, const Key('mining-cargo-gauge'));
            final sell = _rect(tester, const Key('site-deck-sell'));
            final cash = _rect(tester, const Key('mining-cash-chip'));
            expect(gauge.size, const Size.square(58));
            expect(gauge.bottom, lessThanOrEqualTo(canvas.top + .01));
            expect(sell.bottom, lessThanOrEqualTo(canvas.top + .01));
            expect(cash.bottom, lessThanOrEqualTo(canvas.top + .01));
            expect(slot.left, greaterThanOrEqualTo(padding.left + 14 - .01));
            expect(
              slot.right,
              lessThanOrEqualTo(size.width - padding.right - 14 + .01),
            );
          }
        });
      }
    }
  });

  group('map image and pins', () {
    for (final (size, padding) in [
      (const Size(430, 932), const EdgeInsets.only(top: 59, bottom: 34)),
      (
        const Size(874, 402),
        const EdgeInsets.only(left: 59, right: 59, bottom: 21),
      ),
    ]) {
      testWidgets('the painted image puts Landing Basin at its pin centre at '
          '${size.width}x${size.height}', (tester) async {
        await _pumpMap(
          tester,
          view: _freshDeck(),
          size: size,
          padding: padding,
          nextGoal: _goalFor(_stateWith(cash: 100)),
        );
        expect(tester.takeException(), isNull);

        final image = _rect(tester, const Key('world-map-image'));
        final canvas = _rect(tester, const Key('world-map-canvas'));
        final pin = tester.getCenter(
          find.byKey(const Key('world-map-pin-landingBasin')),
        );

        expect(
          pin.dx,
          closeTo(image.left + image.width * (64.6 + 180) / 360, 1.5),
          reason: 'longitude 64.6 must land on the pin centre',
        );
        expect(
          pin.dy,
          closeTo(canvas.top + canvas.height * (78 - 41.5) / 136, 1.5),
          reason: 'latitude 41.5 must land on the pin centre',
        );
        // The same latitude measured against the painted image itself:
        // the art's own 90..-90 range places the pin, not just the crop.
        expect(
          pin.dy,
          closeTo(image.top + image.height * (90 - 41.5) / 180, 1.5),
          reason: 'latitude 41.5 must land on the painted image',
        );
      });
    }

    for (final size in [const Size(1024, 768), const Size(600, 500)]) {
      for (final textScale in [1.0, 1.3]) {
        testWidgets(
          'landscape ${size.width}x${size.height} keeps both longitude edges '
          'inside the safe width and pins clear of the slot at $textScale',
          (tester) async {
            await _pumpMap(
              tester,
              view: _freshDeck(),
              size: size,
              textScale: textScale,
              nextGoal: _goalFor(_stateWith(cash: 100)),
            );
            expect(tester.takeException(), isNull);

            final image = _rect(tester, const Key('world-map-image'));
            expect(image.left, greaterThanOrEqualTo(-.01));
            expect(image.right, lessThanOrEqualTo(size.width + .01));

            final slot = _rect(tester, const Key('world-map-next-goal'));
            for (final id in MiningSiteId.values.take(3)) {
              final target = _rect(tester, Key('world-map-pin-${id.name}'));
              expect(target.width, greaterThanOrEqualTo(44 - .01));
              expect(target.height, greaterThanOrEqualTo(44 - .01));
              expect(
                target.overlaps(slot),
                isFalse,
                reason: '${id.name} target must clear the slot',
              );
            }
          },
        );
      }
    }

    testWidgets('640x360 landscape overflows nothing and clears the slot', (
      tester,
    ) async {
      await _pumpMap(
        tester,
        view: _freshDeck(),
        size: const Size(640, 360),
        nextGoal: _goalFor(_stateWith(cash: 100)),
      );
      expect(tester.takeException(), isNull);

      final slot = _rect(tester, const Key('world-map-next-goal'));
      for (final id in MiningSiteId.values.take(3)) {
        final target = _rect(tester, Key('world-map-pin-${id.name}'));
        expect(
          target.overlaps(slot),
          isFalse,
          reason: '${id.name} target must clear the slot',
        );
      }

      // The slot may cover part of the map but must not shrink or
      // reproject it: the painted viewport keeps the specified 228dp
      // height (360 - 74 header - 58 nav) and the art keeps its 180/136
      // projection. Measure the scroll view itself — the invisible canvas
      // marker would pass even if the painted window collapsed.
      final viewport = _rect(tester, const Key('world-map-scroll'));
      final image = _rect(tester, const Key('world-map-image'));
      expect(viewport.height, closeTo(228, 0.5));
      expect(image.height, closeTo(viewport.height * 180 / 136, 1));

      // Granite Crater sits deepest south, so its pin proves the pins use
      // the same full-map geometry rather than the slot-cleared band.
      final granite = tester.getCenter(
        find.byKey(const Key('world-map-pin-graniteCrater')),
      );
      expect(
        granite.dy,
        closeTo(viewport.top + viewport.height * (78 - (-27)) / 136, 1.5),
      );
      expect(
        granite.dx,
        closeTo(image.left + image.width * (27.5 + 180) / 360, 1.5),
      );
    });

    testWidgets('a failed map image leaves working pins', (tester) async {
      final surveyed = <MiningSiteId>[];
      await _pumpMap(
        tester,
        view: _freshDeck(),
        assetBundle: _MissingMapBundle(),
        surveyed: surveyed,
        nextGoal: _goalFor(_stateWith(cash: 100)),
      );
      expect(tester.takeException(), isNull);

      await tester.tap(find.byKey(const Key('world-map-pin-carbonRidge')));
      await tester.pump();

      expect(find.byKey(const Key('world-map-sheet')), findsOneWidget);
      expect(_sheetName(tester), 'Carbon Ridge');
    });

    testWidgets('the map image decode width is bounded by display density', (
      tester,
    ) async {
      // 430x932 projects the art 1215dp wide; each density requests the
      // next 512px decode bucket, clamped at the 3072px source itself.
      for (final (dpr, expectedKey) in [
        (1.0, 1536),
        (2.0, 2560),
        (3.0, 3072),
      ]) {
        await _pumpMap(
          tester,
          view: _freshDeck(),
          size: const Size(430, 932),
          padding: const EdgeInsets.only(top: 59, bottom: 34),
          devicePixelRatio: dpr,
          nextGoal: _goalFor(_stateWith(cash: 100)),
        );

        final provider = tester
            .widget<Image>(find.byKey(const Key('world-map-image')))
            .image;
        expect(provider, isA<ResizeImage>());
        final resize = provider as ResizeImage;
        expect(resize.width, expectedKey, reason: 'DPR $dpr');
        expect(resize.height, isNull, reason: 'DPR $dpr');
      }
    });

    // Real-decoded-frame evidence needs a working image codec; web's
    // real-image decode is unreliable in this harness, so it stays on VM.
    testWidgets('the map image decodes at the requested bucket size', (
      tester,
    ) async {
      for (final (dpr, expectedDecode) in [
        (1.0, const Size(1536, 768)),
        (2.0, const Size(2560, 1280)),
        (3.0, const Size(3072, 1536)),
      ]) {
        await _pumpMap(
          tester,
          view: _freshDeck(),
          size: const Size(430, 932),
          padding: const EdgeInsets.only(top: 59, bottom: 34),
          devicePixelRatio: dpr,
          nextGoal: _goalFor(_stateWith(cash: 100)),
        );

        expect(
          await _decodedMapImageSize(tester),
          expectedDecode,
          reason: 'DPR $dpr',
        );
      }
    }, skip: kIsWeb);

    testWidgets('a decode-width change keeps the last frame painted while '
        'the replacement loads', (tester) async {
      final bundle = _GatedEarthBundle();
      await _pumpMap(
        tester,
        view: _freshDeck(),
        size: const Size(430, 932),
        padding: const EdgeInsets.only(top: 59, bottom: 34),
        assetBundle: bundle,
        nextGoal: _goalFor(_stateWith(cash: 100)),
      );
      await _settleMapImage(tester);

      RenderImage imageRender() => tester.renderObject<RenderImage>(
        find.descendant(
          of: find.byKey(const Key('world-map-image')),
          matching: find.byType(RawImage),
        ),
      );
      final first = imageRender().image;
      expect(first, isNotNull);

      // Double density requests a different decode bucket, so the image
      // stream restarts; the gated bytes keep the replacement from
      // decoding. gaplessPlayback must hold the previous frame, not blank
      // the map under the pins.
      bundle.arm();
      tester.view.devicePixelRatio = 2;
      tester.view.physicalSize = const Size(860, 1864);
      tester.view.padding = const FakeViewPadding(
        left: 0,
        top: 118,
        right: 0,
        bottom: 68,
      );
      await tester.pump();
      await tester.pump();

      expect(imageRender().image, same(first));

      bundle.release();
      await _settleMapImage(tester);
      expect(imageRender().image, isNot(same(first)));
      expect(tester.takeException(), isNull);
    }, skip: kIsWeb);
  });

  group('pins', () {
    testWidgets('every pin is a 44dp button with its state label', (
      tester,
    ) async {
      final state = _stateWith(
        cash: 100,
        sites: {MiningSiteId.landingBasin: _fullLandingBasin()},
      );
      await _pumpMap(
        tester,
        view: _deckView(state),
        size: const Size(430, 932),
        padding: const EdgeInsets.only(top: 59, bottom: 34),
        nextGoal: _goalFor(state),
      );
      final semantics = tester.ensureSemantics();

      for (final (id, label) in [
        (MiningSiteId.landingBasin, 'Landing Basin, commissioned, full'),
        (MiningSiteId.carbonRidge, 'Carbon Ridge, prospect'),
        (MiningSiteId.graniteCrater, 'Granite Crater, locked'),
      ]) {
        final target = _rect(tester, Key('world-map-pin-${id.name}'));
        expect(target.width, greaterThanOrEqualTo(44 - .01), reason: id.name);
        expect(target.height, greaterThanOrEqualTo(44 - .01), reason: id.name);
        final node = tester
            .getSemantics(find.byKey(Key('world-map-pin-${id.name}')))
            .getSemanticsData();
        expect(node.label, label, reason: id.name);
        expect(node.flagsCollection.isButton, isTrue, reason: id.name);
        expect(node.hasAction(SemanticsAction.tap), isTrue, reason: id.name);
      }
      semantics.dispose();
    });

    testWidgets('a horizontal drag that starts on a pin scrolls the map', (
      tester,
    ) async {
      await _pumpMap(
        tester,
        view: _freshDeck(),
        size: const Size(430, 932),
        padding: const EdgeInsets.only(top: 59, bottom: 34),
      );

      final initialOffset = _scrollOffset(tester);
      final pinCenter = tester.getCenter(
        find.byKey(const Key('world-map-pin-landingBasin')),
      );
      await tester.dragFrom(pinCenter, const Offset(-120, 0));
      await tester.pumpAndSettle();

      expect(_scrollOffset(tester), greaterThan(initialOffset));
    });

    testWidgets('the alert tag rides above a full pin', (tester) async {
      final state = _stateWith(
        cash: 100,
        sites: {MiningSiteId.landingBasin: _fullLandingBasin()},
      );
      await _pumpMap(
        tester,
        view: _deckView(state),
        size: const Size(430, 932),
        padding: const EdgeInsets.only(top: 59, bottom: 34),
      );

      expect(
        find.byKey(const Key('world-map-pin-landingBasin-tag')),
        findsOneWidget,
      );
      expect(find.text('FULL'), findsOneWidget);
      expect(
        find.byKey(const Key('world-map-pin-carbonRidge-tag')),
        findsNothing,
      );
    });

    testWidgets('scrolling a pin out and back works through scroll semantics', (
      tester,
    ) async {
      final surveyed = <MiningSiteId>[];
      final built = <MiningSiteId>[];
      await _pumpMap(
        tester,
        view: _freshDeck(),
        size: const Size(430, 932),
        padding: const EdgeInsets.only(top: 59, bottom: 34),
        surveyed: surveyed,
        built: built,
        nextGoal: _goalFor(_stateWith(cash: 100)),
      );
      final semantics = tester.ensureSemantics();

      final scrollable = tester.state<ScrollableState>(find.byType(Scrollable));
      scrollable.position.jumpTo(scrollable.position.maxScrollExtent);
      await tester.pump();

      // Carbon Ridge sits left of the scrolled window: its 44dp target is
      // fully outside the canvas.
      final canvas = _rect(tester, const Key('world-map-canvas'));
      var carbon = _rect(tester, const Key('world-map-pin-carbonRidge'));
      expect(carbon.right, lessThan(canvas.left));

      // Scroll semantics walk the window back until the pin is inside:
      // scrollRight is the backward action for an LTR map, decreasing the
      // offset toward the western edge where Carbon Ridge sits.
      for (var attempt = 0; attempt < 12; attempt++) {
        tester.semantics.scrollRight(scrollable: find.semantics.scrollable());
        await tester.pumpAndSettle();
        carbon = _rect(tester, const Key('world-map-pin-carbonRidge'));
        if (carbon.overlaps(canvas)) break;
      }
      expect(carbon.overlaps(canvas), isTrue);

      final node = tester
          .getSemantics(find.byKey(const Key('world-map-pin-carbonRidge')))
          .getSemanticsData();
      expect(node.flagsCollection.isButton, isTrue);
      expect(node.hasAction(SemanticsAction.tap), isTrue);

      tester.semantics.performAction(
        find.semantics.byLabel('Carbon Ridge, prospect'),
        SemanticsAction.tap,
      );
      await tester.pump();

      expect(find.byKey(const Key('world-map-sheet')), findsOneWidget);
      expect(surveyed, isEmpty);
      expect(built, isEmpty);
      semantics.dispose();
    });

    testWidgets('scroll actions appear only while the map can move', (
      tester,
    ) async {
      await _pumpMap(
        tester,
        view: _freshDeck(),
        size: const Size(430, 932),
        padding: const EdgeInsets.only(top: 59, bottom: 34),
        nextGoal: _goalFor(_stateWith(cash: 100)),
      );
      final semantics = tester.ensureSemantics();
      SemanticsData canvasData() =>
          find.semantics.scrollable().evaluate().single.getSemanticsData();

      // Initial centring leaves room both ways: both actions are offered.
      var data = canvasData();
      expect(data.hasAction(SemanticsAction.scrollLeft), isTrue);
      expect(data.hasAction(SemanticsAction.scrollRight), isTrue);

      // Parked at the far edge only the backward action remains; a
      // screen-reader swipe forward must not pretend it can advance.
      final scrollable = tester.state<ScrollableState>(find.byType(Scrollable));
      scrollable.position.jumpTo(scrollable.position.maxScrollExtent);
      await tester.pump();
      data = canvasData();
      expect(data.hasAction(SemanticsAction.scrollLeft), isFalse);
      expect(data.hasAction(SemanticsAction.scrollRight), isTrue);

      // At the start only the forward action remains.
      scrollable.position.jumpTo(scrollable.position.minScrollExtent);
      await tester.pump();
      data = canvasData();
      expect(data.hasAction(SemanticsAction.scrollLeft), isTrue);
      expect(data.hasAction(SemanticsAction.scrollRight), isFalse);
      semantics.dispose();
    });

    testWidgets('the selected pin is flagged for screen readers', (
      tester,
    ) async {
      await _pumpMap(
        tester,
        view: _freshDeck(),
        size: const Size(430, 932),
        padding: const EdgeInsets.only(top: 59, bottom: 34),
      );
      final semantics = tester.ensureSemantics();
      SemanticsData pinData(Key key) =>
          tester.getSemantics(find.byKey(key)).getSemanticsData();
      final carbon = const Key('world-map-pin-carbonRidge');
      final granite = const Key('world-map-pin-graniteCrater');
      expect(pinData(carbon).flagsCollection.isSelected, Tristate.isFalse);

      await tester.tap(find.byKey(carbon));
      await tester.pump();
      expect(pinData(carbon).flagsCollection.isSelected, Tristate.isTrue);
      expect(pinData(granite).flagsCollection.isSelected, Tristate.isFalse);

      // Tapping the selected pin again clears the flag with the
      // selection itself.
      await tester.tap(find.byKey(carbon));
      await tester.pump();
      expect(pinData(carbon).flagsCollection.isSelected, Tristate.isFalse);
      semantics.dispose();
    });

    testWidgets('scroll actions follow the extent across rotation', (
      tester,
    ) async {
      await _pumpMap(
        tester,
        view: _freshDeck(),
        size: const Size(640, 360),
        nextGoal: _goalFor(_stateWith(cash: 100)),
      );
      final semantics = tester.ensureSemantics();

      // Landscape's extent is zero, so the canvas offers no scroll
      // actions at all.
      expect(find.semantics.scrollable(), findsNothing);

      // Rotating to portrait grows the extent while the offset stays at
      // zero; no pixel listener fires, so only a scroll-metrics rebuild
      // can offer the forward action.
      tester.view.physicalSize = const Size(430, 932);
      await tester.pump();
      await tester.pump();

      final data = find.semantics
          .scrollable()
          .evaluate()
          .single
          .getSemanticsData();
      expect(data.hasAction(SemanticsAction.scrollLeft), isTrue);
      expect(data.hasAction(SemanticsAction.scrollRight), isFalse);
      semantics.dispose();
    });

    testWidgets('portrait-to-landscape rotation re-syncs the pin overlay', (
      tester,
    ) async {
      await _pumpMap(
        tester,
        view: _freshDeck(),
        size: const Size(390, 844),
        nextGoal: _goalFor(_stateWith(cash: 100)),
      );
      // The centred opening leaves a real scroll offset behind.
      expect(_scrollOffset(tester), greaterThan(0));

      // Rotating the same mounted screen collapses the extent to zero;
      // the scrollable corrects its offset without notifying listeners.
      tester.view.physicalSize = const Size(844, 390);
      await tester.pump();
      await tester.pump();
      await tester.pump();
      expect(tester.takeException(), isNull);

      // Every pin centre must sit on the painted image again — the overlay
      // cannot keep the stale portrait offset.
      final image = _rect(tester, const Key('world-map-image'));
      for (final (id, lon, lat) in [
        (MiningSiteId.landingBasin, 64.6, 41.5),
        (MiningSiteId.carbonRidge, 19.0, 50.2),
        (MiningSiteId.graniteCrater, 27.5, -27.0),
      ]) {
        final pin = tester.getCenter(
          find.byKey(Key('world-map-pin-${id.name}')),
        );
        expect(
          pin.dx,
          closeTo(image.left + image.width * (lon + 180) / 360, 1.5),
          reason: '${id.name} longitude must land on its pin centre',
        );
        expect(
          pin.dy,
          closeTo(image.top + image.height * (90 - lat) / 180, 1.5),
          reason: '${id.name} latitude must land on its pin centre',
        );
      }

      // The targets are live, not just painted: Carbon Ridge's sheet opens.
      await tester.tap(find.byKey(const Key('world-map-pin-carbonRidge')));
      await tester.pump();
      expect(find.byKey(const Key('world-map-sheet')), findsOneWidget);
      expect(_sheetName(tester), 'Carbon Ridge');
    });

    testWidgets('a compact landscape starts unscrolled with low pins clear', (
      tester,
    ) async {
      await _pumpMap(
        tester,
        view: _freshDeck(),
        size: const Size(360, 320),
        textScale: 1.0,
        initialSiteId: MiningSiteId.graniteCrater,
        reducedMotion: true,
        nextGoal: _goalFor(_stateWith(cash: 100)),
      );
      // Frames for the post-frame scroll callback and the metrics resync.
      await tester.pump();
      await tester.pump();
      expect(tester.takeException(), isNull);

      // The filled free height makes the art wider than the window, so the
      // map scrolls — but it opens at offset zero: centring the initial
      // site would drag the already visible pins back under the slot.
      final scrollable = tester.state<ScrollableState>(find.byType(Scrollable));
      expect(scrollable.position.maxScrollExtent, greaterThan(0));
      expect(_scrollOffset(tester), 0);

      final slot = _rect(tester, const Key('world-map-next-goal'));
      final granite = _rect(tester, const Key('world-map-pin-graniteCrater'));
      expect(granite.width, greaterThanOrEqualTo(44 - .01));
      expect(granite.height, greaterThanOrEqualTo(44 - .01));
      expect(
        granite.overlaps(slot),
        isFalse,
        reason: 'the low pin must clear the goal strip at rest',
      );
    });

    testWidgets('a compact landscape goal scrolls into the slot-clear band', (
      tester,
    ) async {
      await _pumpMap(
        tester,
        view: _freshDeck(),
        size: const Size(320, 320),
        textScale: 1.0,
        reducedMotion: true,
        nextGoal: _graniteGoal,
      );

      await tester.tap(find.byKey(const Key('world-map-next-goal')));
      await tester.pump();
      await tester.pump();
      expect(tester.takeException(), isNull);

      expect(find.byKey(const Key('world-map-sheet')), findsOneWidget);
      expect(_sheetName(tester), 'Granite Crater');
      // The landscape target anchors in the slot-clear band, not the
      // viewport centre, so the offset actually moves.
      expect(_scrollOffset(tester), greaterThan(0));

      final sheet = _rect(tester, const Key('world-map-sheet'));
      final granite = _rect(tester, const Key('world-map-pin-graniteCrater'));
      expect(
        granite.overlaps(sheet),
        isFalse,
        reason: 'the scrolled pin target must clear the sheet',
      );
    });

    testWidgets('compact semantic paging always reaches the slot-clear '
        'band', (tester) async {
      await _pumpMap(
        tester,
        view: _freshDeck(),
        size: const Size(440, 435),
        nextGoal: _goalFor(_stateWith(cash: 100)),
      );
      final semantics = tester.ensureSemantics();
      await tester.pump();

      final slot = _rect(tester, const Key('world-map-next-goal'));
      final canvas = _rect(tester, const Key('world-map-canvas'));
      SemanticsData scrollableData() =>
          find.semantics.scrollable().evaluate().single.getSemanticsData();
      // The band explicit scroll targeting aims at: the map window right
      // of the slot's right edge, the pin target's 22dp halves inside both
      // edges — _scrollToSite's clearMin/clearMax in viewport terms.
      bool graniteClearsBand() {
        final pin = _rect(tester, const Key('world-map-pin-graniteCrater'));
        return pin.left >= slot.right && pin.right <= canvas.right;
      }

      // Granite Crater sits in the slot's row, so only horizontal paging
      // can clear it — and a page sized to the viewport can stride over
      // the whole band, leaving no reachable offset that reveals it.
      var granite = _rect(tester, const Key('world-map-pin-graniteCrater'));
      expect(
        granite.top < slot.bottom && granite.bottom > slot.top,
        isTrue,
        reason: 'the low pin must share the slot\'s row for this to matter',
      );

      // Page through every reachable offset in both directions: scrollLeft
      // advances east while it is offered, scrollRight walks back once the
      // eastern extent parks it. A bounded sweep must land the full 44dp
      // target inside the band before the sheet can open.
      var found = graniteClearsBand();
      for (var attempt = 0; attempt < 40 && !found; attempt++) {
        final data = scrollableData();
        final forward = data.hasAction(SemanticsAction.scrollLeft);
        final backward = data.hasAction(SemanticsAction.scrollRight);
        if (!forward && !backward) break;
        if (forward) {
          tester.semantics.scrollLeft(scrollable: find.semantics.scrollable());
        } else {
          tester.semantics.scrollRight(scrollable: find.semantics.scrollable());
        }
        await tester.pumpAndSettle();
        found = graniteClearsBand();
      }
      expect(
        found,
        isTrue,
        reason:
            'no reachable scroll offset placed Granite Crater\'s '
            'target in the slot-clear band',
      );

      granite = _rect(tester, const Key('world-map-pin-graniteCrater'));
      expect(granite.width, greaterThanOrEqualTo(44 - .01));
      expect(granite.height, greaterThanOrEqualTo(44 - .01));

      tester.semantics.performAction(
        find.semantics.byLabel('Granite Crater, locked'),
        SemanticsAction.tap,
      );
      await tester.pump();

      expect(find.byKey(const Key('world-map-sheet')), findsOneWidget);
      expect(_sheetName(tester), 'Granite Crater');
      semantics.dispose();
    });

    testWidgets('a compact landscape at the reachability floor keeps every '
        'pin clear of the slot', (tester) async {
      await _pumpMap(
        tester,
        view: _freshDeck(),
        size: const Size(360, 360),
        textScale: 1.3,
        reducedMotion: true,
        nextGoal: _goalFor(_stateWith(cash: 100)),
      );
      // Frames for the post-frame scroll callback and the metrics resync.
      await tester.pump();
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(_scrollOffset(tester), 0);

      // Above the ~306dp height floor the height-filled art spreads far
      // enough that no authored pin's complete 44dp target starts under
      // the slot — the documented reachability boundary.
      final slot = _rect(tester, const Key('world-map-next-goal'));
      for (final id in [
        MiningSiteId.landingBasin,
        MiningSiteId.carbonRidge,
        MiningSiteId.graniteCrater,
      ]) {
        final pin = _rect(tester, Key('world-map-pin-${id.name}'));
        expect(pin.width, greaterThanOrEqualTo(44 - .01), reason: id.name);
        expect(pin.height, greaterThanOrEqualTo(44 - .01), reason: id.name);
        expect(
          pin.overlaps(slot),
          isFalse,
          reason: '${id.name} must start clear of the slot at the floor',
        );
      }
      // Granite Crater shares the slot's row, so its clearance is the
      // horizontal kind this floor actually guarantees.
      final granite = _rect(tester, const Key('world-map-pin-graniteCrater'));
      expect(
        granite.top < slot.bottom && granite.bottom > slot.top,
        isTrue,
        reason: 'the floor check must cover a pin in the slot\'s row',
      );
    });

    testWidgets('the selected pin halo blooms outside the grown marker', (
      tester,
    ) async {
      await _pumpMap(
        tester,
        view: _freshDeck(),
        size: const Size(430, 932),
        padding: const EdgeInsets.only(top: 59, bottom: 34),
      );

      final haloKey = const Key('world-map-pin-carbonRidge-halo');
      expect(find.byKey(haloKey), findsNothing);

      await tester.tap(find.byKey(const Key('world-map-pin-carbonRidge')));
      await tester.pump();

      // This viewport caps the pin diameter at 30, so the halo is 30 × 1.7
      // = 51 — larger than the grown 1.25 marker it centres on.
      final halo = _rect(tester, haloKey);
      expect(halo.width, closeTo(51, 0.5));
      expect(halo.height, closeTo(51, 0.5));
      final pin = _rect(tester, const Key('world-map-pin-carbonRidge'));
      expect(pin.width, closeTo(44, 0.5));
      expect(pin.height, closeTo(44, 0.5));
      expect(halo.center.dx, closeTo(pin.center.dx, 0.5));
      expect(halo.center.dy, closeTo(pin.center.dy, 0.5));
    });
  });

  group('the slot', () {
    testWidgets('selecting a pin opens its sheet without moving the map', (
      tester,
    ) async {
      await _pumpMap(
        tester,
        view: _freshDeck(),
        size: const Size(430, 932),
        padding: const EdgeInsets.only(top: 59, bottom: 34),
        nextGoal: _goalFor(_stateWith(cash: 100)),
      );
      final before = _scrollOffset(tester);

      await tester.tap(find.byKey(const Key('world-map-pin-carbonRidge')));
      await tester.pump();

      expect(find.byKey(const Key('world-map-sheet')), findsOneWidget);
      expect(find.byKey(const Key('world-map-next-goal')), findsNothing);
      expect(_scrollOffset(tester), before);

      // Tapping the selected pin again closes the sheet back to the goal.
      await tester.tap(find.byKey(const Key('world-map-pin-carbonRidge')));
      await tester.pump();
      expect(find.byKey(const Key('world-map-sheet')), findsNothing);
      expect(find.byKey(const Key('world-map-next-goal')), findsOneWidget);
      expect(_scrollOffset(tester), before);

      // Tapping the empty map closes it the same way.
      await tester.tap(find.byKey(const Key('world-map-pin-carbonRidge')));
      await tester.pump();
      expect(find.byKey(const Key('world-map-sheet')), findsOneWidget);
      final canvas = _rect(tester, const Key('world-map-canvas'));
      await tester.tapAt(Offset(canvas.center.dx + 60, canvas.top + 12));
      await tester.pump();
      expect(find.byKey(const Key('world-map-sheet')), findsNothing);
      expect(_scrollOffset(tester), before);
    });

    testWidgets('switching pins re-points the one sheet', (tester) async {
      await _pumpMap(
        tester,
        view: _freshDeck(),
        size: const Size(430, 932),
        padding: const EdgeInsets.only(top: 59, bottom: 34),
      );

      await tester.tap(find.byKey(const Key('world-map-pin-carbonRidge')));
      await tester.pump();
      expect(_sheetName(tester), 'Carbon Ridge');

      await tester.tap(find.byKey(const Key('world-map-pin-graniteCrater')));
      await tester.pump();
      expect(_sheetName(tester), 'Granite Crater');
    });

    testWidgets('a prospect pin offers Survey and calls it once', (
      tester,
    ) async {
      final surveyed = <MiningSiteId>[];
      final built = <MiningSiteId>[];
      await _pumpMap(
        tester,
        view: _freshDeck(),
        size: const Size(430, 932),
        padding: const EdgeInsets.only(top: 59, bottom: 34),
        surveyed: surveyed,
        built: built,
      );

      await tester.tap(find.byKey(const Key('world-map-pin-carbonRidge')));
      await tester.pump();

      expect(find.byKey(const Key('world-map-sheet')), findsOneWidget);
      expect(
        find.byKey(const Key('site-card-carbonRidge-yield')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('site-card-carbonRidge-sale')),
        findsOneWidget,
      );
      final survey = find.byKey(const Key('site-card-carbonRidge-survey'));
      expect(survey, findsOneWidget);

      await tester.tap(survey);
      await tester.pump();
      expect(surveyed, <MiningSiteId>[MiningSiteId.carbonRidge]);
      expect(built, isEmpty);
    });

    testWidgets('a cash-blocked prospect shows the shipped reason', (
      tester,
    ) async {
      final surveyed = <MiningSiteId>[];
      await _pumpMap(
        tester,
        view: _freshDeck(cash: 0),
        size: const Size(430, 932),
        padding: const EdgeInsets.only(top: 59, bottom: 34),
        surveyed: surveyed,
      );

      await tester.tap(find.byKey(const Key('world-map-pin-carbonRidge')));
      await tester.pump();

      final semantics = tester.ensureSemantics();
      final node = tester
          .getSemantics(find.byKey(const Key('site-card-carbonRidge-survey')))
          .getSemanticsData();
      expect(node.label, contains('Need'));
      expect(node.hasAction(SemanticsAction.tap), isFalse);

      await tester.tap(find.byKey(const Key('site-card-carbonRidge-survey')));
      await tester.pump();
      expect(surveyed, isEmpty);
      semantics.dispose();
    });

    testWidgets('a locked pin shows its blocker and stays inert', (
      tester,
    ) async {
      final surveyed = <MiningSiteId>[];
      final built = <MiningSiteId>[];
      await _pumpMap(
        tester,
        view: _freshDeck(),
        size: const Size(430, 932),
        padding: const EdgeInsets.only(top: 59, bottom: 34),
        surveyed: surveyed,
        built: built,
      );

      await tester.tap(find.byKey(const Key('world-map-pin-graniteCrater')));
      await tester.pump();

      expect(find.byKey(const Key('world-map-sheet')), findsOneWidget);
      // The pill names the site Granite Crater waits on.
      expect(find.text('Carbon Ridge'), findsWidgets);
      final survey = find.byKey(const Key('site-card-graniteCrater-survey'));
      expect(survey, findsOneWidget);

      await tester.tap(survey);
      await tester.pump();
      expect(surveyed, isEmpty);
      expect(built, isEmpty);
    });

    testWidgets('a surveyed pin offers Build and calls it once', (
      tester,
    ) async {
      final built = <MiningSiteId>[];
      final state = _stateWith(
        cash: 1000,
        sites: {
          MiningSiteId.carbonRidge: _progress(stage: MiningSiteStage.surveyed),
        },
      );
      await _pumpMap(
        tester,
        view: _deckView(state),
        size: const Size(430, 932),
        padding: const EdgeInsets.only(top: 59, bottom: 34),
        built: built,
      );

      await tester.tap(find.byKey(const Key('world-map-pin-carbonRidge')));
      await tester.pump();

      final build = find.byKey(const Key('site-card-carbonRidge-build'));
      expect(build, findsOneWidget);
      await tester.tap(build);
      await tester.pump();
      expect(built, <MiningSiteId>[MiningSiteId.carbonRidge]);
    });

    testWidgets('a built pin offers Enter through the play action', (
      tester,
    ) async {
      final entered = <MiningSiteId>[];
      await _pumpMap(
        tester,
        view: _freshDeck(),
        size: const Size(430, 932),
        padding: const EdgeInsets.only(top: 59, bottom: 34),
        entered: entered,
      );

      await tester.tap(find.byKey(const Key('world-map-pin-landingBasin')));
      await tester.pump();

      expect(
        find.byKey(const Key('site-card-landingBasin-yield')),
        findsNothing,
      );
      final enter = find.byKey(const Key('world-map-enter-landingBasin'));
      expect(enter, findsOneWidget);

      await tester.tap(enter);
      await tester.pump();
      expect(entered, <MiningSiteId>[MiningSiteId.landingBasin]);
    });

    testWidgets(
      'the survey-to-build swap keeps the pin selected and swallows the '
      'double tap',
      (tester) async {
        final prospectView = _deckView(
          _stateWith(
            cash: 1000,
            sites: {
              MiningSiteId.carbonRidge: _progress(),
              MiningSiteId.graniteCrater: _progress(
                stage: MiningSiteStage.surveyed,
              ),
            },
          ),
        );
        final surveyedView = _deckView(
          _stateWith(
            cash: 1000,
            sites: {
              MiningSiteId.carbonRidge: _progress(
                stage: MiningSiteStage.surveyed,
              ),
              MiningSiteId.graniteCrater: _progress(
                stage: MiningSiteStage.surveyed,
              ),
            },
          ),
        );
        final surveyed = <MiningSiteId>[];
        final built = <MiningSiteId>[];
        await _pumpMap(
          tester,
          view: prospectView,
          size: const Size(430, 932),
          padding: const EdgeInsets.only(top: 59, bottom: 34),
          surveyed: surveyed,
          built: built,
        );

        await tester.tap(find.byKey(const Key('world-map-pin-carbonRidge')));
        await tester.pump();
        await tester.tap(find.byKey(const Key('site-card-carbonRidge-survey')));
        await tester.pump();
        expect(surveyed, <MiningSiteId>[MiningSiteId.carbonRidge]);

        // The controller's survey lands: the same sheet now offers Build,
        // and the shipped guard swallows the trailing half of the double tap.
        await _pumpMap(
          tester,
          view: surveyedView,
          size: const Size(430, 932),
          padding: const EdgeInsets.only(top: 59, bottom: 34),
          surveyed: surveyed,
          built: built,
        );
        expect(find.byKey(const Key('world-map-sheet')), findsOneWidget);
        expect(
          find.byKey(const Key('site-card-carbonRidge-build')),
          findsOneWidget,
        );

        await tester.tap(find.byKey(const Key('site-card-carbonRidge-build')));
        await tester.pump();
        expect(built, isEmpty);

        // Switching to another surveyed pin clears the guard: its Build tap
        // lands inside the same window.
        await tester.tap(find.byKey(const Key('world-map-pin-graniteCrater')));
        await tester.pump();
        await tester.tap(
          find.byKey(const Key('site-card-graniteCrater-build')),
        );
        await tester.pump();
        expect(built, <MiningSiteId>[MiningSiteId.graniteCrater]);
      },
    );
  });

  group('the site sheet rows', () {
    testWidgets('a locked sheet puts art, name and the action on the first '
        'row and the chips on the second', (tester) async {
      await _pumpMap(
        tester,
        view: _freshDeck(),
        size: const Size(640, 360),
        nextGoal: _goalFor(_stateWith(cash: 100)),
      );
      await tester.tap(find.byKey(const Key('world-map-pin-graniteCrater')));
      await tester.pump();
      expect(tester.takeException(), isNull);

      final sheetRect = _rect(tester, const Key('world-map-sheet'));
      final iconRect = tester.getRect(
        find.descendant(
          of: find.byKey(const Key('world-map-sheet')),
          matching: find.byType(MiningResourceIcon),
        ),
      );
      final nameRect = _rect(tester, const Key('world-map-sheet-name'));
      final pillRect = _rect(
        tester,
        const Key('site-card-graniteCrater-survey'),
      );
      final yieldRect = _rect(
        tester,
        const Key('site-card-graniteCrater-yield'),
      );
      final saleRect = _rect(tester, const Key('site-card-graniteCrater-sale'));

      // First row: the art and name sit inside the action's band and the
      // action ends the content row at the sheet's right padding. The
      // name may stand taller than the pill once it wraps to a second
      // line, so its check is a shared band, not containment.
      expect(iconRect.top, greaterThanOrEqualTo(pillRect.top - .5));
      expect(iconRect.bottom, lessThanOrEqualTo(pillRect.bottom + .5));
      expect(nameRect.top, lessThan(pillRect.bottom));
      expect(nameRect.bottom, greaterThan(pillRect.top));
      expect(pillRect.left, greaterThan(nameRect.right));
      // The 1dp border plus 8dp padding inset the content row.
      expect(pillRect.right, closeTo(sheetRect.right - 9, .5));

      // Second row: the yield and sale chips sit below the action row.
      expect(yieldRect.top, greaterThanOrEqualTo(pillRect.bottom));
      expect(saleRect.top, greaterThanOrEqualTo(pillRect.bottom));
      expect(saleRect.left, greaterThanOrEqualTo(yieldRect.left));
    });

    testWidgets('a built sheet puts Enter on the first row and the cargo '
        'bar on the second', (tester) async {
      await _pumpMap(
        tester,
        view: _freshDeck(),
        size: const Size(430, 932),
        padding: const EdgeInsets.only(top: 59, bottom: 34),
      );
      await tester.tap(find.byKey(const Key('world-map-pin-landingBasin')));
      await tester.pump();
      expect(tester.takeException(), isNull);

      final sheetRect = _rect(tester, const Key('world-map-sheet'));
      final nameRect = _rect(tester, const Key('world-map-sheet-name'));
      final enterRect = _rect(
        tester,
        const Key('world-map-enter-landingBasin'),
      );
      final cargoRect = tester.getRect(
        find.descendant(
          of: find.byKey(const Key('world-map-sheet')),
          matching: find.byType(MiningSiteCargoBar),
        ),
      );

      // The name stays up in the action row; Enter ends it at the right
      // padding and the cargo bar is the second row.
      expect(nameRect.bottom, lessThanOrEqualTo(enterRect.bottom + .5));
      expect(enterRect.right, closeTo(sheetRect.right - 9, .5));
      expect(cargoRect.top, greaterThanOrEqualTo(enterRect.bottom));
      expect(
        find.descendant(
          of: find.byKey(const Key('world-map-sheet')),
          matching: find.byKey(const Key('site-card-landingBasin-yield')),
        ),
        findsNothing,
      );
    });

    testWidgets('a slot too narrow for the pill still lays out without '
        'overflow', (tester) async {
      await _pumpMap(
        tester,
        view: _freshDeck(),
        size: const Size(440, 320),
        textScale: 1.3,
        nextGoal: _goalFor(_stateWith(cash: 100)),
      );
      await tester.tap(find.byKey(const Key('world-map-pin-carbonRidge')));
      await tester.pump();

      expect(tester.takeException(), isNull);
      expect(find.byKey(const Key('world-map-sheet')), findsOneWidget);
      expect(
        find.byKey(const Key('site-card-carbonRidge-survey')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('site-card-carbonRidge-yield')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('site-card-carbonRidge-sale')),
        findsOneWidget,
      );
    });

    testWidgets('a locked sheet keeps a readable blocker when the window '
        'narrows after selection', (tester) async {
      await _pumpMap(
        tester,
        view: _freshDeck(),
        size: const Size(640, 360),
        textScale: 1.3,
        nextGoal: _goalFor(_stateWith(cash: 100)),
      );
      // Granite Crater is the only site-blocked pin; at 640 its target
      // still clears the slot, so it can be selected before narrowing.
      await tester.tap(find.byKey(const Key('world-map-pin-graniteCrater')));
      await tester.pump();
      expect(find.byKey(const Key('world-map-sheet')), findsOneWidget);

      // Below the spec sizes the compact pill still fits at its natural
      // width, so the blocker reason must stay readable — today it even
      // paints complete — rather than collapsing to a couple of glyphs
      // at an 84dp pill, while the name yields to a real prefix.
      tester.view.physicalSize = const Size(440, 320);
      await tester.pump();
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.byKey(const Key('world-map-sheet')), findsOneWidget);

      final pillRect = _rect(
        tester,
        const Key('site-card-graniteCrater-survey'),
      );
      expect(
        pillRect.width,
        greaterThan(130),
        reason: 'the blocker must keep real width, not an 84dp sliver',
      );
      final reason = tester.renderObject<RenderParagraph>(
        find.text('Carbon Ridge'),
      );
      expect(
        _paintedChars(reason),
        greaterThanOrEqualTo(9),
        reason: 'the blocker reason must stay readable',
      );
      final namePara = tester.renderObject<RenderParagraph>(
        find.byKey(const Key('world-map-sheet-name')),
      );
      expect(
        _paintedChars(namePara),
        greaterThanOrEqualTo(2),
        reason: 'the site name must still paint a real prefix',
      );
    });
  });

  group('the site sheet at spec sizes', () {
    for (final (size, padding, initialSite) in [
      (const Size(640, 360), EdgeInsets.zero, null),
      (const Size(600, 500), EdgeInsets.zero, null),
      (
        const Size(874, 402),
        const EdgeInsets.only(left: 59, right: 59, bottom: 21),
        null,
      ),
      (const Size(1024, 768), EdgeInsets.zero, null),
      (
        const Size(360, 640),
        const EdgeInsets.only(top: 24),
        MiningSiteId.graniteCrater,
      ),
      (
        const Size(390, 844),
        const EdgeInsets.only(top: 47, bottom: 34),
        MiningSiteId.graniteCrater,
      ),
      (
        const Size(430, 932),
        const EdgeInsets.only(top: 59, bottom: 34),
        MiningSiteId.graniteCrater,
      ),
    ]) {
      for (final scale in [1.0, 1.3]) {
        testWidgets('a locked sheet renders its art, reason and name at '
            '${size.width}x${size.height} scale $scale', (tester) async {
          await _pumpMap(
            tester,
            view: _freshDeck(),
            size: size,
            padding: padding,
            textScale: scale,
            initialSiteId: initialSite,
            nextGoal: _goalFor(_stateWith(cash: 100)),
          );
          expect(tester.takeException(), isNull);

          await tester.tap(
            find.byKey(const Key('world-map-pin-graniteCrater')),
          );
          await tester.pump();
          expect(tester.takeException(), isNull);

          // The spec's art stays in the compact sheet: locked pins carry
          // a padlock, not the resource art, so the sheet is the only
          // place this site shows it.
          expect(
            find.descendant(
              of: find.byKey(const Key('world-map-sheet')),
              matching: find.byType(MiningResourceIcon),
            ),
            findsOneWidget,
            reason: 'the compact sheet keeps the spec resource art',
          );

          // The blocker reason must paint every glyph: maxLines alone
          // would pass a truncated 'Carbon…', so count the glyphs that
          // really paint.
          final reason = tester.renderObject<RenderParagraph>(
            find.text('Carbon Ridge'),
          );
          expect(reason.didExceedMaxLines, isFalse);
          expect(
            _paintedChars(reason),
            'Carbon Ridge'.length,
            reason: 'the blocker reason must paint complete',
          );

          // The ticket mockup wraps the site name onto two lines rather
          // than demanding one, so at every spec size the full name must
          // paint — measured glyph by glyph, not inferred from width.
          final namePara = tester.renderObject<RenderParagraph>(
            find.byKey(const Key('world-map-sheet-name')),
          );
          expect(namePara.didExceedMaxLines, isFalse);
          expect(
            _paintedChars(namePara),
            'Granite Crater'.length,
            reason: 'the wrapped site name must paint complete',
          );
          expect(_sheetName(tester), 'Granite Crater');

          // The rest of the sheet contract is unchanged: chips and the
          // inert pill all still render.
          expect(
            find.byKey(const Key('site-card-graniteCrater-yield')),
            findsOneWidget,
          );
          expect(
            find.byKey(const Key('site-card-graniteCrater-sale')),
            findsOneWidget,
          );
          expect(
            find.byKey(const Key('site-card-graniteCrater-survey')),
            findsOneWidget,
          );
        });
      }
    }
  });

  group('the next goal', () {
    testWidgets('a site-step goal selects its pin and scrolls to it', (
      tester,
    ) async {
      final goals = <MiningGoalTarget>[];
      await _pumpMap(
        tester,
        view: _freshDeck(),
        size: const Size(430, 932),
        padding: const EdgeInsets.only(top: 59, bottom: 34),
        nextGoal: _surveyCarbonGoal,
        goals: goals,
      );

      await tester.tap(find.byKey(const Key('world-map-next-goal')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('world-map-sheet')), findsOneWidget);
      expect(_sheetName(tester), 'Carbon Ridge');
      expect(goals, isEmpty, reason: 'the map consumes site-step targets');

      // Carbon Ridge's content x is 671.1 of 1214.1; centring it in the
      // 430 viewport lands the scroll at 456.1 of the 784.1 extent.
      expect(_scrollOffset(tester), closeTo(456.1, 2));
    });

    testWidgets('other goal targets forward to the caller', (tester) async {
      final goals = <MiningGoalTarget>[];
      await _pumpMap(
        tester,
        view: _freshDeck(),
        size: const Size(430, 932),
        padding: const EdgeInsets.only(top: 59, bottom: 34),
        nextGoal: _goalFor(_stateWith(cash: 100)),
        goals: goals,
      );

      await tester.tap(find.byKey(const Key('world-map-next-goal')));
      await tester.pump();

      expect(goals, hasLength(1));
      expect(goals.single.kind, isNot(MiningGoalTargetKind.siteStep));
    });

    testWidgets('a null goal handler keeps non-site goals informational', (
      tester,
    ) async {
      // No `goals` list means onGoalSelected is null: a target the map
      // cannot consume itself must not look or tap like an action.
      await _pumpMap(
        tester,
        view: _freshDeck(),
        size: const Size(430, 932),
        padding: const EdgeInsets.only(top: 59, bottom: 34),
        nextGoal: _mineLandingGoal,
      );
      final semantics = tester.ensureSemantics();

      expect(find.byKey(const Key('next-goal-chevron')), findsNothing);
      final node = tester
          .getSemantics(find.byKey(const Key('world-map-next-goal')))
          .getSemanticsData();
      expect(node.flagsCollection.isButton, isFalse);
      expect(node.hasAction(SemanticsAction.tap), isFalse);

      await tester.tap(find.byKey(const Key('world-map-next-goal')));
      await tester.pump();
      expect(find.byKey(const Key('world-map-sheet')), findsNothing);
      semantics.dispose();

      // A site-step goal is still consumed locally with no external
      // handler: it selects the pin and opens its sheet.
      await _pumpMap(
        tester,
        view: _freshDeck(),
        size: const Size(430, 932),
        padding: const EdgeInsets.only(top: 59, bottom: 34),
        nextGoal: _surveyCarbonGoal,
      );
      await tester.tap(find.byKey(const Key('world-map-next-goal')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('world-map-sheet')), findsOneWidget);
      expect(_sheetName(tester), 'Carbon Ridge');
    });

    testWidgets('with animations disabled the goal scroll jumps', (
      tester,
    ) async {
      await _pumpMap(
        tester,
        view: _freshDeck(),
        size: const Size(430, 932),
        padding: const EdgeInsets.only(top: 59, bottom: 34),
        nextGoal: _surveyCarbonGoal,
        reducedMotion: true,
      );

      await tester.tap(find.byKey(const Key('world-map-next-goal')));
      await tester.pump();

      // jumpTo lands inside the first frame; an animation would still be
      // travelling.
      expect(_scrollOffset(tester), closeTo(456.1, 2));
      expect(find.byKey(const Key('world-map-sheet')), findsOneWidget);
    });
  });

  group('chrome', () {
    testWidgets('the view toggle reports the Sites switch', (tester) async {
      final shown = <Object?>[];
      await _pumpMap(
        tester,
        view: _freshDeck(),
        size: const Size(430, 932),
        padding: const EdgeInsets.only(top: 59, bottom: 34),
        shownDeck: shown,
      );

      final toggle = find.byKey(const Key('world-map-sites-toggle'));
      expect(toggle, findsOneWidget);
      expect(
        _rect(tester, const Key('mining-cargo-gauge')).size,
        const Size.square(58),
      );

      await tester.tap(toggle);
      await tester.pump();
      expect(shown, hasLength(1));
    });

    testWidgets('portrait opens centred on the last entered site', (
      tester,
    ) async {
      await _pumpMap(
        tester,
        view: _freshDeck(),
        size: const Size(430, 932),
        padding: const EdgeInsets.only(top: 59, bottom: 34),
        initialSiteId: MiningSiteId.graniteCrater,
      );
      await tester.pump();

      // Granite Crater's content x is 699.6 of 1214.1; centring it lands
      // the scroll at 484.6 of the 784.1 extent.
      expect(_scrollOffset(tester), closeTo(484.6, 2));
    });

    testWidgets('an initial site outside the body falls back to the first '
        'pin', (tester) async {
      const size = Size(430, 932);
      const padding = EdgeInsets.only(top: 59, bottom: 34);
      await _pumpMap(tester, view: _freshDeck(), size: size, padding: padding);
      await tester.pump();
      final firstPinOffset = _scrollOffset(tester);

      // Unmount so the second pump builds a fresh state: an identical
      // widget type would reuse the first screen's state and never rerun
      // initState.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();

      // frozenBasin belongs to Lunar Frontier: it is not one of this
      // body's pins, so the documented fallback centres the first pin
      // exactly like no id at all.
      await _pumpMap(
        tester,
        view: _freshDeck(),
        size: size,
        padding: padding,
        initialSiteId: MiningSiteId.frozenBasin,
      );
      await tester.pump();

      expect(_scrollOffset(tester), closeTo(firstPinOffset, 0.01));
      final canvas = _rect(tester, const Key('world-map-canvas'));
      final pin = tester.getCenter(
        find.byKey(const Key('world-map-pin-landingBasin')),
      );
      expect(pin.dx, closeTo(canvas.center.dx, 1));
    });

    testWidgets('navigation forwards its destination', (tester) async {
      final destinations = <MiningNavigationDestination>[];
      await _pumpMap(
        tester,
        view: _freshDeck(),
        size: const Size(430, 932),
        padding: const EdgeInsets.only(top: 59, bottom: 34),
        destinations: destinations,
      );

      await tester.tap(find.byKey(const Key('mining-nav-technology')));
      await tester.pump();
      expect(destinations, [MiningNavigationDestination.technology]);
    });
  });
}
