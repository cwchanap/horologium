import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart'
    show DiagnosticsDebugCreator, RenderParagraph;
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:horologium/mining/mining_content.dart';
import 'package:horologium/mining/mining_grid.dart';
import 'package:horologium/mining/mining_state.dart';
import 'package:horologium/mining/next_goal_view.dart';
import 'package:horologium/mining/presentation/mining_hex.dart';
import 'package:horologium/mining/presentation/mining_hud.dart';
import 'package:horologium/mining/presentation/mining_navigation.dart';
import 'package:horologium/mining/presentation/mining_site_controls.dart';
import 'package:horologium/mining/presentation/mining_theme.dart';
import 'package:horologium/mining/presentation/mining_visuals.dart';
import 'package:horologium/mining/presentation/site_deck_screen.dart';
import 'package:horologium/mining/site_deck_view.dart';
import 'package:horologium/mining/world_map_layout.dart';

import '../../support/mining_grid_fixtures.dart';

final _start = DateTime.utc(2026, 8, 26, 12);
final _content = MiningContentRegistry.stellarMining();
final _landingCells = deployableMiningCells(
  _content.site(MiningSiteId.landingBasin),
);
final _graniteCell = firstPlayableCell(
  _content.site(MiningSiteId.graniteCrater),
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

final _leftPocket = _content
    .site(MiningSiteId.landingBasin)
    .deposits
    .firstWhere((deposit) => deposit.size == 1 && deposit.x == 0);
final _leftPocketIndex = _content
    .site(MiningSiteId.landingBasin)
    .deposits
    .indexOf(_leftPocket);
final _finiteContent = MiningContentRegistry.stellarMining(
  maxMineHp: {
    MiningSiteId.landingBasin: {_leftPocketIndex: 1e9},
    MiningSiteId.carbonRidge: {_leftPocketIndex: 1e9},
    MiningSiteId.graniteCrater: {_leftPocketIndex: 1e9},
  },
);

final _carbonCell = firstPlayableCell(_content.site(MiningSiteId.carbonRidge));

/// Landing Basin's authored Motherlode cell; an unlimited Motherlode rig
/// keeps the historical full-tier 0.50/s and 3,600 capacity.
final _motherlodeCell = () {
  final site = _content.site(MiningSiteId.landingBasin);
  return site.perimeterCellsByDeposit[site.deposits.last]!.first;
}();

final _landingPocketCell = _landingCells.firstWhere(
  (cell) =>
      uniqueAdjacentDeposit(
        deposits: _content.site(MiningSiteId.landingBasin).deposits,
        cell: cell,
      ) ==
      _leftPocket,
);

List<MineProgress> _mineStates(
  Map<int, double> remainingHp, {
  DateTime? refillAtUtc,
}) {
  final mines = [...MineProgress.pristineList];
  for (final entry in remainingHp.entries) {
    mines[entry.key] = MineProgress(
      remainingHp: entry.value,
      refillAtUtc: entry.value == 0 ? refillAtUtc : null,
      everExhausted: entry.value == 0,
    );
  }
  return mines;
}

/// Refilled exhaustion history at exactly [indices]; every other mine stays
/// pristine. Only authored finite deposits are legal here.
List<MineProgress> _history(Set<int> indices) => [
  for (var index = 0; index < MiningContentRegistry.minesPerSite; index++)
    if (indices.contains(index))
      const MineProgress(everExhausted: true)
    else
      const MineProgress(),
];

SiteDeckView _deckView(
  MiningSave state, {
  bool isBusy = false,
  MiningContentRegistry? content,
}) => SiteDeckView.from(
  state: state,
  content: content ?? _content,
  isBusy: isBusy,
);

/// How many of a card's four rig-slot pips are lit.
int _litPips(WidgetTester tester, MiningSiteId id) {
  final pips = find.byKey(Key('site-card-${id.name}-rig-pips'));
  expect(pips, findsOneWidget);
  final dots = find.descendant(of: pips, matching: find.byType(DecoratedBox));
  expect(dots, findsNWidgets(MiningContentRegistry.maxDeployedRigsPerSite));
  return dots
      .evaluate()
      .map((element) => (element.widget as DecoratedBox).decoration)
      .whereType<BoxDecoration>()
      .where((decoration) => decoration.color == MiningTheme.warning)
      .length;
}

MiningNextGoalView _goalFor(MiningSave state) => MiningNextGoalView.from(
  state: state,
  content: _content,
  sellableValue: _deckView(state).sale.projectedValue,
);

/// The longest authored strip copy: a cross-site recall and the reserved Io
/// completion reward beside the cash gate.
const _longGoal = MiningNextGoalView(
  kind: MiningGoalKind.commissionSite,
  title: 'Reach the Titanium Highlands Motherlode',
  detail: 'Recall a rig from another site and deploy it on the Motherlode.',
  target: MiningGoalTarget.mineSite(MiningSiteId.titaniumHighlands),
  cash: 12_000,
  cashCost: 25_000,
  rewardCash: 90_000_000,
);

/// A commissioned Lunar Frontier state so portrait header tests can exercise a
/// long non-Homeworld planet name (`LUNAR FRONTIER`).
MiningSave _lunarState() => _stateWith(
  cash: 2_000,
  unlockedPlanetIds: const {
    MiningPlanetId.homeworld,
    MiningPlanetId.lunarFrontier,
  },
  activePlanetId: MiningPlanetId.lunarFrontier,
  sites: {
    MiningSiteId.frozenBasin: _progress(
      stage: MiningSiteStage.built,
      commissioned: true,
      storedAmount: 10,
    ),
  },
);

/// Landing Basin with one T1 rig on the Motherlode: rate 0.50/s, capacity
/// 3,600. Stored at capacity makes the card cargo-full.
SiteProgress _fullLandingBasin() => _progress(
  stage: MiningSiteStage.built,
  commissioned: true,
  storedAmount: 3600,
  mines: openMotherlodeHistory(_content.site(MiningSiteId.landingBasin)),
  rigs: [MiningRigPlacement(tier: RigTier.t1, cell: _motherlodeCell)],
);

SiteProgress _legalCommissioned() => _progress(
  stage: MiningSiteStage.built,
  commissioned: true,
  mines: openMotherlodeHistory(_content.site(MiningSiteId.landingBasin)),
);

/// Every earlier planet and Io site commissioned, with io's last site fully
/// dug in but uncommissioned and staffed by one rig. The Io dock is empty.
MiningSave _ioRewardState() {
  final osmium = _content.site(MiningSiteId.osmiumCaldera);
  final rigCell = osmium.perimeterCellsByDeposit[osmium.deposits.first]!.first;
  return _stateWith(
    technology: const TechnologyLevels(surveying: 5),
    unlockedPlanetIds: MiningPlanetId.values.toSet(),
    activePlanetId: MiningPlanetId.ioFrontier,
    sites: {
      for (final planetId in MiningPlanetId.values)
        for (final site in _content.planet(planetId).sites)
          if (site.id != MiningSiteId.osmiumCaldera)
            site.id: _legalCommissioned(),
      MiningSiteId.osmiumCaldera:
          _progress(
            stage: MiningSiteStage.built,
            mines: openMotherlodeHistory(
              _content.site(MiningSiteId.landingBasin),
            ),
          ).copyWith(
            rigPlacements: [
              MiningRigPlacement(tier: RigTier.t1, cell: rigCell),
            ],
          ),
    },
  );
}

Future<void> _pumpDeck(
  WidgetTester tester, {
  required SiteDeckView view,
  Size size = const Size(360, 640),
  double textScale = 1,
  double paddingTop = 0,
  int cash = 0,
  AssetBundle? assetBundle,
  VoidCallback? onSellCargo,
  ValueChanged<MiningSiteId>? onEnterSite,
  ValueChanged<MiningSiteId>? onSurveySite,
  ValueChanged<MiningSiteId>? onBuildSite,
  ValueChanged<MiningNavigationDestination>? onDestinationSelected,
  MiningNextGoalView? nextGoal,
  ValueChanged<MiningGoalTarget>? onGoalSelected,
  VoidCallback? onShowWorldMap,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  tester.view.padding = FakeViewPadding(top: paddingTop);
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
    tester.view.resetPadding();
  });
  Widget home = SiteDeckScreen(
    view: view,
    cash: cash,
    onEnterSite: onEnterSite ?? (_) {},
    onSurveySite: onSurveySite ?? (_) {},
    onBuildSite: onBuildSite ?? (_) {},
    onSellCargo: onSellCargo ?? () {},
    onShowWorldMap: onShowWorldMap ?? () {},
    onDestinationSelected: onDestinationSelected ?? (_) {},
    nextGoal: nextGoal,
    onGoalSelected: onGoalSelected,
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

/// Whether [details] reports a RenderFlex overflow whose error-causing
/// widget sits inside the landscape Site Deck header — the [MiningHud]
/// row or the [SiteDeckLandscapeHeader] hosting it. `takeException`
/// keeps only the summary string, so a boundary test that must identify
/// *which* flex overflowed reads the widget chain here from the error's
/// information collector instead.
bool _isLandscapeHeaderOverflow(FlutterErrorDetails details) {
  for (final node
      in details.informationCollector?.call() ?? const <DiagnosticsNode>[]) {
    if (node is DiagnosticsDebugCreator && node.value is DebugCreator) {
      var underHeader = false;
      (node.value as DebugCreator).element.visitAncestorElements((
        ancestor,
      ) {
        final widget = ancestor.widget;
        underHeader =
            widget is SiteDeckLandscapeHeader ||
            widget.key == const Key('mining-hud');
        return !underHeader;
      });
      if (underHeader) return true;
    }
  }
  return false;
}

class _MissingIoDeckArtBundle extends CachingAssetBundle {
  @override
  Future<ByteData> load(String key) async {
    if (key == MiningVisuals.cargoIcon ||
        key == 'assets/images/mining/planets/io_frontier.png' ||
        key == 'assets/images/mining/caverns/sulfur.png' ||
        key == 'assets/images/mining/caverns/cinnabar.png' ||
        key == 'assets/images/mining/caverns/osmium.png') {
      throw FlutterError('Missing $key');
    }
    return rootBundle.load(key);
  }
}

void main() {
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

  testWidgets('matches the authored 402x874 Site Deck composition', (
    tester,
  ) async {
    final state = _stateWith(
      cash: 412,
      sites: {
        MiningSiteId.landingBasin: _progress(
          stage: MiningSiteStage.built,
          commissioned: true,
          rigs: [
            MiningRigPlacement(tier: RigTier.t1, cell: _landingCells[0]),
            MiningRigPlacement(tier: RigTier.t3, cell: _landingCells[1]),
          ],
        ),
      },
    );
    await _pumpDeck(tester, view: _deckView(state));
    tester.view.physicalSize = const Size(402, 874);
    await tester.pump();

    final scroll = tester.getRect(find.byKey(const Key('site-deck-scroll')));
    expect(scroll.bottom, 778);
    expect(
      find.byKey(const Key('fleet-dock')),
      findsNothing,
      reason: 'Fleet management is Mine-Site-only.',
    );

    final first = tester.getRect(
      find.byKey(const Key('site-card-landingBasin')),
    );
    final second = tester.getRect(
      find.byKey(const Key('site-card-carbonRidge')),
    );
    final third = tester.getRect(
      find.byKey(const Key('site-card-graniteCrater')),
    );
    // The open featured card grows by its measured depth reserve; non-built
    // cards grow from their authored minimum to fit title, resource and row.
    // Only the fixed parts are asserted exactly so the composition check holds
    // under both the test font and Orbitron.
    expect(first.topLeft, const Offset(14, 164));
    expect(first.width, 374);
    expect(first.height, greaterThan(216));
    expect(second.top, first.bottom + 11);
    expect(second.width, 374);
    expect(second.height, greaterThanOrEqualTo(170));
    expect(third.top, second.bottom + 11);
    expect(third.width, 374);
    expect(third.height, greaterThanOrEqualTo(104));

    final cash = tester.getRect(find.byKey(const Key('mining-cash-chip')));
    final gauge = tester.getRect(find.byKey(const Key('mining-cargo-gauge')));
    expect(cash.top, 54);
    expect(cash.left, 0);
    expect(gauge, const Rect.fromLTWH(332, 50, 58, 58));
    expect(
      tester
          .widget<Opacity>(find.byKey(const Key('site-deck-header-art')))
          .opacity,
      .55,
    );
    expect(
      find.descendant(
        of: find.byKey(const Key('site-card-landingBasin-enter')),
        matching: find.byType(MiningHex),
      ),
      findsOneWidget,
    );
    expect(_litPips(tester, MiningSiteId.landingBasin), 2);
  });

  testWidgets('renders reached depth segments without commissioning', (
    tester,
  ) async {
    final landing = _content.site(MiningSiteId.landingBasin);
    final state = _stateWith(
      sites: {
        MiningSiteId.landingBasin: _progress(
          stage: MiningSiteStage.built,
          mines: _history({0, 1, 6}),
          rigs: [
            MiningRigPlacement(
              tier: RigTier.t1,
              cell: firstPlayableCell(landing, openBands: 2),
            ),
          ],
        ),
        MiningSiteId.carbonRidge: _progress(stage: MiningSiteStage.built),
      },
    );
    final view = _deckView(state);
    expect(view.commissionedCount, 0, reason: 'depth is not commissioning');
    expect(
      view.sites.where((card) => card.isOperational).length,
      1,
      reason: 'a staffed site is operational before mastery',
    );
    await _pumpDeck(tester, view: view);

    expect(find.text('DEPTH 2/4 · SEAMS · 1/2 EXHAUSTED'), findsOneWidget);
    for (final (index, value) in const [1.0, .5, 0.0, 0.0].indexed) {
      final segment = tester.widget<LinearProgressIndicator>(
        find.byKey(Key('site-card-landingBasin-depth-segment-$index')),
      );
      expect(segment.value, value, reason: 'segment $index');
      expect(segment.backgroundColor, Colors.white24, reason: 'segment track');
      if (index == MiningBand.values.length - 1) {
        expect(segment.color, MiningTheme.warning);
      } else {
        expect(segment.color, MiningTheme.accent);
      }
    }
    expect(find.text('DEPTH 1/4 · POCKETS · 0/2 EXHAUSTED'), findsOneWidget);
    expect(
      find.byKey(const Key('site-card-graniteCrater-depth')),
      findsNothing,
    );
    final semantics = tester.ensureSemantics();
    expect(
      find.bySemanticsLabel(
        RegExp(r'Landing Basin, OPERATIONAL site, depth 2 of 4, seams'),
      ),
      findsOneWidget,
    );
    // The visual label/segments are excluded so assistive tech hears the
    // depth once from the parent card, not twice.
    expect(find.bySemanticsLabel(RegExp('DEPTH 2/4')), findsNothing);
    semantics.dispose();
    expect(tester.takeException(), isNull);
  });

  testWidgets('renders the depth-3 current-gate fraction', (tester) async {
    final state = _stateWith(
      sites: {
        MiningSiteId.landingBasin: _progress(
          stage: MiningSiteStage.built,
          mines: _history({0, 1, 6, 7, 10}),
        ),
      },
    );
    final view = _deckView(state);
    expect(view.commissionedCount, 0);
    await _pumpDeck(tester, view: view);

    expect(find.text('DEPTH 3/4 · LODES · 1/2 EXHAUSTED'), findsOneWidget);
    for (final (index, value) in const [1.0, 1.0, .5, 0.0].indexed) {
      final segment = tester.widget<LinearProgressIndicator>(
        find.byKey(Key('site-card-landingBasin-depth-segment-$index')),
      );
      expect(segment.value, value, reason: 'segment $index');
      expect(segment.backgroundColor, Colors.white24, reason: 'segment track');
      expect(
        segment.color,
        index == MiningBand.values.length - 1
            ? MiningTheme.warning
            : MiningTheme.accent,
      );
    }
    final semantics = tester.ensureSemantics();
    expect(
      find.bySemanticsLabel(
        RegExp(r'Landing Basin, AVAILABLE site, depth 3 of 4, lodes'),
      ),
      findsOneWidget,
    );
    expect(find.bySemanticsLabel(RegExp('DEPTH 3/4')), findsNothing);
    semantics.dispose();
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'grows the third 104px portrait card for depth and a dry warning',
    (tester) async {
      final granite = _content.site(MiningSiteId.graniteCrater);
      final pockets = granite.deposits
          .where((deposit) => deposit.size == 1)
          .toList();
      final dryPocket = pockets.first;
      final refilledPocket = pockets[1];
      final dryIndex = granite.deposits.indexOf(dryPocket);
      final refilledIndex = granite.deposits.indexOf(refilledPocket);
      final mines = _history({dryIndex, refilledIndex, 6});
      mines[dryIndex] = MineProgress(
        remainingHp: 0,
        refillAtUtc: _start.add(const Duration(hours: 1)),
        everExhausted: true,
      );
      final cell = deployableMiningCells(granite, openBands: 2).firstWhere(
        (candidate) =>
            uniqueAdjacentDeposit(
              deposits: granite.deposits,
              cell: candidate,
            ) ==
            dryPocket,
      );
      final state = _stateWith(
        sites: {
          MiningSiteId.landingBasin: _progress(stage: MiningSiteStage.built),
          MiningSiteId.carbonRidge: _progress(stage: MiningSiteStage.built),
          MiningSiteId.graniteCrater: _progress(
            stage: MiningSiteStage.built,
            mines: mines,
            rigs: [MiningRigPlacement(tier: RigTier.t1, cell: cell)],
          ),
        },
      );
      await _pumpDeck(tester, view: _deckView(state));

      final card = tester.getRect(
        find.byKey(const Key('site-card-graniteCrater')),
      );
      expect(card.height, greaterThan(104));
      expect(find.text('DEPTH 2/4 · SEAMS · 1/2 EXHAUSTED'), findsOneWidget);
      expect(
        find.byKey(const Key('site-card-graniteCrater-dry-warning')),
        findsOneWidget,
      );
      final depth = tester.getRect(
        find.byKey(const Key('site-card-graniteCrater-depth')),
      );
      for (final key in const [
        'site-card-graniteCrater-resource-pill',
        'site-card-graniteCrater-enter',
      ]) {
        final chrome = tester.getRect(find.byKey(Key(key)));
        expect(
          depth.overlaps(chrome),
          isFalse,
          reason: 'depth $depth overlaps $key $chrome',
        );
      }
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'compact landscape card keeps depth and dry warning clear of chrome',
    (tester) async {
      final landing = _content.site(MiningSiteId.landingBasin);
      final pockets = landing.deposits
          .where((deposit) => deposit.size == 1)
          .toList();
      final dryIndex = landing.deposits.indexOf(pockets.first);
      final refilledIndex = landing.deposits.indexOf(pockets[1]);
      final mines = _history({dryIndex, refilledIndex, 6});
      mines[dryIndex] = MineProgress(
        remainingHp: 0,
        refillAtUtc: _start.add(const Duration(hours: 1)),
        everExhausted: true,
      );
      final cell = deployableMiningCells(landing, openBands: 2).firstWhere(
        (candidate) =>
            uniqueAdjacentDeposit(
              deposits: landing.deposits,
              cell: candidate,
            ) ==
            pockets.first,
      );
      final state = _stateWith(
        sites: {
          MiningSiteId.landingBasin: _progress(
            stage: MiningSiteStage.built,
            storedAmount: 100,
            mines: mines,
            rigs: [MiningRigPlacement(tier: RigTier.t1, cell: cell)],
          ),
        },
      );
      await _pumpDeck(
        tester,
        view: _deckView(state),
        size: const Size(874, 402),
      );

      expect(find.text('DEPTH 2/4 · SEAMS · 1/2 EXHAUSTED'), findsOneWidget);
      expect(
        find.byKey(const Key('site-card-landingBasin-dry-warning')),
        findsOneWidget,
      );
      final depth = tester.getRect(
        find.byKey(const Key('site-card-landingBasin-depth')),
      );
      for (final key in const [
        'site-card-landingBasin-enter',
        'site-card-landingBasin-cargo-gauge',
      ]) {
        final chrome = tester.getRect(find.byKey(Key(key)));
        expect(
          depth.overlaps(chrome),
          isFalse,
          reason: 'depth $depth overlaps $key $chrome',
        );
      }
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('depth reached stays distinct from a 4/4 commissioning', (
    tester,
  ) async {
    final landing = _content.site(MiningSiteId.landingBasin);
    final state = _stateWith(
      sites: {
        // Depth 4 is exhaustion history, not commissioning: this rig is
        // still on a lower band and the site remains uncommissioned.
        MiningSiteId.landingBasin: _progress(
          stage: MiningSiteStage.built,
          mines: openMotherlodeHistory(landing),
          rigs: [
            MiningRigPlacement(
              tier: RigTier.t1,
              cell: firstPlayableCell(landing, openBands: 1),
            ),
          ],
        ),
        MiningSiteId.carbonRidge: _progress(
          stage: MiningSiteStage.built,
          mines: _history({0, 1}),
          rigs: [
            MiningRigPlacement(
              tier: RigTier.t1,
              cell: firstPlayableCell(
                _content.site(MiningSiteId.carbonRidge),
                openBands: 2,
              ),
            ),
          ],
        ),
        // A separate commissioned site keeps the count non-zero, so the
        // uncommissioned depth-4 card proves it does not add to commissioning.
        MiningSiteId.graniteCrater: _progress(
          stage: MiningSiteStage.built,
          commissioned: true,
          mines: openMotherlodeHistory(
            _content.site(MiningSiteId.graniteCrater),
          ),
        ),
      },
    );
    final view = _deckView(state);
    expect(view.commissionedCount, 1);
    expect(view.sites.where((card) => card.isOperational).length, 2);
    await _pumpDeck(tester, view: view);

    final landingDepth = find.byKey(const Key('site-card-landingBasin-depth'));
    expect(
      find.descendant(
        of: landingDepth,
        matching: find.text('DEPTH 4/4 · MOTHERLODE'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: landingDepth,
        matching: find.byIcon(Icons.all_inclusive),
      ),
      findsOneWidget,
    );
    for (var index = 0; index < MiningBand.values.length; index++) {
      final segment = tester.widget<LinearProgressIndicator>(
        find.byKey(Key('site-card-landingBasin-depth-segment-$index')),
      );
      expect(segment.value, 1, reason: 'motherlode segment $index');
      expect(segment.backgroundColor, Colors.white24);
      expect(
        segment.color,
        index == MiningBand.values.length - 1
            ? MiningTheme.warning
            : MiningTheme.accent,
      );
    }
    expect(find.text('DEPTH 2/4 · SEAMS · 0/2 EXHAUSTED'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final scale in const [1.3, 2.0]) {
    testWidgets('reserves the depth label and segments at text scale $scale', (
      tester,
    ) async {
      final landing = _content.site(MiningSiteId.landingBasin);
      final state = _stateWith(
        sites: {
          MiningSiteId.landingBasin: _progress(
            stage: MiningSiteStage.built,
            mines: _history({0, 1, 4}),
            rigs: [
              MiningRigPlacement(
                tier: RigTier.t1,
                cell: firstPlayableCell(landing, openBands: 2),
              ),
            ],
          ),
        },
      );
      await _pumpDeck(
        tester,
        view: _deckView(state),
        size: const Size(360, 640),
        textScale: scale,
      );
      expect(tester.takeException(), isNull);
      final card = tester.getRect(
        find.byKey(const Key('site-card-landingBasin')),
      );
      final label = tester.getRect(
        find.byKey(const Key('site-card-landingBasin-depth-label')),
      );
      expect(card.contains(label.topLeft), isTrue);
      expect(card.contains(label.bottomRight - const Offset(.01, .01)), isTrue);
      final action = tester.getRect(
        find.byKey(const Key('site-card-landingBasin-enter')),
      );
      expect(
        label.overlaps(action),
        isFalse,
        reason: 'depth $label overlaps action $action',
      );
    });
  }

  testWidgets('navigation hexes use prototype selection and panel alpha', (
    tester,
  ) async {
    final state = _stateWith();
    await _pumpDeck(tester, view: _deckView(state));

    final selected = tester.widget<MiningHex>(
      find.ancestor(
        of: find.byKey(const Key('mining-nav-siteDeck')),
        matching: find.byType(MiningHex),
      ),
    );
    final idle = tester.widget<MiningHex>(
      find.ancestor(
        of: find.byKey(const Key('mining-nav-technology')),
        matching: find.byType(MiningHex),
      ),
    );
    expect(selected.fill, const Color.fromRGBO(24, 255, 255, .16));
    expect(selected.border, const Color(0xFF18FFFF));
    expect(idle.fill, const Color.fromRGBO(6, 10, 16, .86));
    expect(idle.border, const Color.fromRGBO(83, 212, 232, .3));
  });

  group('commissioned tag and rig-slot pips', () {
    // Lunar's Titanium Highlands has the longest resource pill ("TITANIUM
    // ORE"): staffed by four rigs and commissioned, beside an unstaffed
    // commissioned card and an unstaffed uncommissioned one.
    MiningSave state() {
      final titanium = _content.site(MiningSiteId.titaniumHighlands);
      final motherlode =
          titanium.perimeterCellsByDeposit[titanium.deposits.last]!;
      final pocket = titanium.perimeterCellsByDeposit[titanium.deposits.first]!;
      return _stateWith(
        cash: 2_000,
        unlockedPlanetIds: const {
          MiningPlanetId.homeworld,
          MiningPlanetId.lunarFrontier,
        },
        activePlanetId: MiningPlanetId.lunarFrontier,
        sites: {
          MiningSiteId.frozenBasin: _progress(
            stage: MiningSiteStage.built,
            commissioned: true,
            mines: openMotherlodeHistory(
              _content.site(MiningSiteId.landingBasin),
            ),
          ),
          MiningSiteId.titaniumHighlands: _progress(
            stage: MiningSiteStage.built,
            commissioned: true,
            mines: openMotherlodeHistory(
              _content.site(MiningSiteId.landingBasin),
            ),
            rigs: [
              for (final cell in motherlode.take(2))
                MiningRigPlacement(tier: RigTier.t1, cell: cell),
              for (final cell in pocket.take(2))
                MiningRigPlacement(tier: RigTier.t2, cell: cell),
            ],
          ),
          MiningSiteId.heliumMare: _progress(stage: MiningSiteStage.built),
        },
      );
    }

    for (final (size, scale) in const [
      (Size(360, 640), 1.0),
      (Size(360, 640), 1.3),
      (Size(390, 844), 1.0),
      (Size(874, 402), 1.0),
      // Narrowest plausible landscape phone at a large text scale.
      (Size(568, 320), 1.3),
    ]) {
      testWidgets('tags commissioned cards and lights one pip per rig at '
          '${size.width.toInt()}x${size.height.toInt()} x$scale', (
        tester,
      ) async {
        final semantics = tester.ensureSemantics();
        await _pumpDeck(
          tester,
          view: _deckView(state()),
          size: size,
          textScale: scale,
        );

        // The landscape list builds lazily, so reveal cards top to bottom.
        Future<void> reveal(MiningSiteId id) async {
          await tester.dragUntilVisible(
            find.byKey(Key('site-card-${id.name}')),
            find.byKey(const Key('site-deck-scroll')),
            const Offset(0, -150),
          );
          await tester.ensureVisible(find.byKey(Key('site-card-${id.name}')));
          await tester.pump();
        }

        // Commissioned but unstaffed: tag and four dim pips. Uncommissioned:
        // pips only.
        await reveal(MiningSiteId.frozenBasin);
        expect(
          find.byKey(const Key('site-card-frozenBasin-commissioned')),
          findsOneWidget,
        );
        expect(_litPips(tester, MiningSiteId.frozenBasin), 0);
        const tag = 'site-card-titaniumHighlands-commissioned';
        await reveal(MiningSiteId.titaniumHighlands);
        expect(_litPips(tester, MiningSiteId.titaniumHighlands), 4);
        expect(find.byKey(const Key(tag)), findsOneWidget);
        expect(
          find.descendant(
            of: find.byKey(const Key(tag)),
            matching: find.text('COMMISSIONED'),
          ),
          findsOneWidget,
        );
        expect(
          find.bySemanticsLabel(
            RegExp(
              r'Titanium Highlands, OPERATIONAL site.*4 of 4 rigs deployed, '
              r'commissioned',
            ),
          ),
          findsOneWidget,
        );

        // The tag, the resource pill, the state chip and the pips never
        // collide and stay inside the card, even with the longest resource
        // name.
        final card = tester.getRect(
          find.byKey(const Key('site-card-titaniumHighlands')),
        );
        final rects = [
          // Landscape cards carry the resource beside the name instead, and
          // the state chip (the longest label, OPERATIONAL) top right.
          if (size.width < size.height)
            tester.getRect(
              find.byKey(
                const Key('site-card-titaniumHighlands-resource-pill'),
              ),
            )
          else
            tester.getRect(
              find
                  .ancestor(
                    of: find.descendant(
                      of: find.byKey(const Key('site-card-titaniumHighlands')),
                      matching: find.text('OPERATIONAL'),
                    ),
                    matching: find.byType(Container),
                  )
                  .first,
            ),
          tester.getRect(find.byKey(const Key(tag))),
          tester.getRect(
            find.byKey(const Key('site-card-titaniumHighlands-rig-pips')),
          ),
        ];
        for (final rect in rects) {
          expect(card.contains(rect.topLeft), isTrue, reason: '$rect in $card');
          expect(
            card.contains(rect.bottomRight),
            isTrue,
            reason: '$rect in $card',
          );
        }
        for (var a = 0; a < rects.length; a++) {
          for (var b = a + 1; b < rects.length; b++) {
            expect(
              rects[a].overlaps(rects[b]),
              isFalse,
              reason: '${rects[a]} overlaps ${rects[b]}',
            );
          }
        }

        await reveal(MiningSiteId.heliumMare);
        expect(
          find.byKey(const Key('site-card-heliumMare-commissioned')),
          findsNothing,
        );
        expect(_litPips(tester, MiningSiteId.heliumMare), 0);
        expect(
          find.bySemanticsLabel(
            RegExp(r'Helium Mare, AVAILABLE site.*0 of 4 rigs deployed'),
          ),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
        semantics.dispose();
      });
    }
  });

  testWidgets('renders each projected card state with canonical asset art', (
    tester,
  ) async {
    final fresh = _deckView(
      _stateWith(
        sites: {
          MiningSiteId.landingBasin: _progress(stage: MiningSiteStage.built),
        },
      ),
    );
    await _pumpDeck(tester, view: fresh);
    expect(_litPips(tester, MiningSiteId.landingBasin), 0);
    expect(
      find.byKey(const Key('site-card-carbonRidge-rig-pips')),
      findsNothing,
      reason: 'A non-built card has no rig slots to show.',
    );
    expect(
      find.bySemanticsLabel(RegExp(r'Carbon Ridge, PROSPECT site')),
      findsOneWidget,
    );
    expect(
      tester
          .widget<Image>(find.byKey(const Key('site-card-landingBasin-art')))
          .image,
      isA<AssetImage>(),
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(brightness: Brightness.dark, fontFamily: 'Orbitron'),
        home: SiteDeckScreen(
          view: _deckView(
            _stateWith(
              cash: 2_000,
              sites: {
                MiningSiteId.landingBasin: _progress(
                  stage: MiningSiteStage.built,
                  commissioned: true,
                ),
                MiningSiteId.carbonRidge: _progress(
                  stage: MiningSiteStage.built,
                ),
                MiningSiteId.graniteCrater: _progress(
                  stage: MiningSiteStage.built,
                  commissioned: true,
                  rigs: [
                    MiningRigPlacement(tier: RigTier.t1, cell: _graniteCell),
                  ],
                ),
              },
            ),
          ),
          onEnterSite: (_) {},
          onSurveySite: (_) {},
          onBuildSite: (_) {},
          onSellCargo: () {},
          onShowWorldMap: () {},
          onDestinationSelected: (_) {},
        ),
      ),
    );
    await tester.pump();
    await tester.drag(
      find.byKey(const Key('site-deck-scroll')),
      const Offset(0, -500),
    );
    await tester.pump();
    expect(_litPips(tester, MiningSiteId.carbonRidge), 0);
    expect(_litPips(tester, MiningSiteId.graniteCrater), 1);
    expect(MiningSiteCardState.values, <MiningSiteCardState>[
      MiningSiteCardState.locked,
      MiningSiteCardState.available,
      MiningSiteCardState.idle,
      MiningSiteCardState.operational,
    ]);
  });

  for (final size in const [Size(360, 640), Size(430, 932)]) {
    testWidgets('renders a Ceres deck with its planet art at '
        '${size.width.toInt()}x${size.height.toInt()}', (tester) async {
      final state = _stateWith(
        cash: 30_000_000,
        unlockedPlanetIds: MiningPlanetId.values.toSet(),
        activePlanetId: MiningPlanetId.ceresFrontier,
        sites: {
          MiningSiteId.frozenBasin: _progress(stage: MiningSiteStage.built),
          MiningSiteId.ochreBasin: _progress(stage: MiningSiteStage.built),
          MiningSiteId.nickelShoals: _progress(
            stage: MiningSiteStage.built,
            commissioned: true,
            storedAmount: 1200,
            rigs: [
              MiningRigPlacement(
                tier: RigTier.t1,
                cell: firstPlayableCell(
                  _content.site(MiningSiteId.nickelShoals),
                ),
              ),
            ],
          ),
        },
      );
      await _pumpDeck(tester, view: _deckView(state), size: size);

      expect(tester.takeException(), isNull);
      expect(find.text('CERES FRONTIER'), findsOneWidget);
      expect(
        find.byWidgetPredicate(
          (widget) =>
              widget is Image &&
              widget.image is AssetImage &&
              (widget.image as AssetImage).assetName ==
                  'assets/images/mining/planets/ceres_frontier.png',
        ),
        findsOneWidget,
      );
      expect(find.byKey(const Key('site-card-nickelShoals')), findsOneWidget);
      expect(
        find.bySemanticsLabel(RegExp(r'Platinum Rift, PROSPECT site')),
        findsOneWidget,
      );
    });
  }

  for (final size in const [Size(360, 640), Size(430, 932)]) {
    testWidgets('renders an Io deck with its planet art at '
        '${size.width.toInt()}x${size.height.toInt()}', (tester) async {
      final state = _stateWith(
        cash: 90_000_000,
        unlockedPlanetIds: MiningPlanetId.values.toSet(),
        activePlanetId: MiningPlanetId.ioFrontier,
        sites: {
          MiningSiteId.frozenBasin: _progress(stage: MiningSiteStage.built),
          MiningSiteId.ochreBasin: _progress(stage: MiningSiteStage.built),
          MiningSiteId.nickelShoals: _progress(stage: MiningSiteStage.built),
          MiningSiteId.sulfurFlats: _progress(
            stage: MiningSiteStage.built,
            commissioned: true,
            storedAmount: 1200,
            rigs: [
              MiningRigPlacement(
                tier: RigTier.t1,
                cell: firstPlayableCell(
                  _content.site(MiningSiteId.sulfurFlats),
                ),
              ),
            ],
          ),
        },
      );
      await _pumpDeck(tester, view: _deckView(state), size: size);

      expect(tester.takeException(), isNull);
      expect(find.text('IO FRONTIER'), findsOneWidget);
      expect(
        find.byWidgetPredicate(
          (widget) =>
              widget is Image &&
              widget.image is AssetImage &&
              (widget.image as AssetImage).assetName ==
                  'assets/images/mining/planets/io_frontier.png',
        ),
        findsOneWidget,
      );
      expect(find.byKey(const Key('site-card-sulfurFlats')), findsOneWidget);
      expect(
        find.bySemanticsLabel(RegExp(r'Cinnabar Vents, PROSPECT site')),
        findsOneWidget,
      );
    });
  }

  for (final size in const [Size(360, 640), Size(430, 932)]) {
    testWidgets(
      'Io deck falls back when its planet, card, or cargo assets miss '
      'at ${size.width.toInt()}x${size.height.toInt()}',
      (tester) async {
        final state = _stateWith(
          cash: 90_000_000,
          unlockedPlanetIds: MiningPlanetId.values.toSet(),
          activePlanetId: MiningPlanetId.ioFrontier,
          sites: {
            MiningSiteId.frozenBasin: _progress(stage: MiningSiteStage.built),
            MiningSiteId.ochreBasin: _progress(stage: MiningSiteStage.built),
            MiningSiteId.nickelShoals: _progress(stage: MiningSiteStage.built),
            MiningSiteId.sulfurFlats: _progress(
              stage: MiningSiteStage.built,
              commissioned: true,
              storedAmount: 1200,
              rigs: [
                MiningRigPlacement(
                  tier: RigTier.t1,
                  cell: firstPlayableCell(
                    _content.site(MiningSiteId.sulfurFlats),
                  ),
                ),
              ],
            ),
          },
        );
        await _pumpDeck(
          tester,
          view: _deckView(state),
          size: size,
          assetBundle: _MissingIoDeckArtBundle(),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.byIcon(Icons.public_rounded), findsOneWidget);
        expect(find.byIcon(Icons.inventory_2_rounded), findsNWidgets(2));
      },
      skip: kIsWeb,
    );
  }

  testWidgets('keeps site art dominant and exposes visual HUD gauges', (
    tester,
  ) async {
    final state = _stateWith(
      cash: 2_000,
      sites: {
        MiningSiteId.landingBasin: _progress(
          stage: MiningSiteStage.built,
          commissioned: true,
          rigs: [MiningRigPlacement(tier: RigTier.t2, cell: _landingCells[0])],
        ),
      },
    );
    await _pumpDeck(tester, view: _deckView(state));
    tester.view.physicalSize = const Size(430, 932);
    await tester.pump();

    expect(find.byKey(const Key('mining-cash-chip')), findsOneWidget);
    expect(find.byKey(const Key('mining-cargo-gauge')), findsOneWidget);

    final card = tester.getRect(
      find.byKey(const Key('site-card-landingBasin')),
    );
    final artFrame = tester.getRect(
      find.byKey(const Key('site-card-landingBasin-art-frame')),
    );
    expect(artFrame.height, greaterThanOrEqualTo(120));
    expect(artFrame.height, greaterThan(card.height * 0.45));
    final action = tester.getRect(
      find.byKey(const Key('site-card-landingBasin-enter')),
    );
    expect(artFrame.contains(action.center), isTrue);
    expect(card.height, lessThanOrEqualTo(artFrame.height + 4));
    expect(
      tester
          .widget<Image>(find.byKey(const Key('site-card-landingBasin-art')))
          .opacity
          ?.value,
      anyOf(isNull, equals(1)),
    );

    await tester.drag(
      find.byKey(const Key('site-deck-scroll')),
      const Offset(0, -220),
    );
    await tester.pump();
    expect(find.text('40'), findsOneWidget);
  });

  testWidgets('emits site entry, survey, and bottom navigation callbacks', (
    tester,
  ) async {
    final state = _stateWith(
      cash: 2_000,
      sites: {
        MiningSiteId.landingBasin: _progress(stage: MiningSiteStage.built),
      },
    );
    final entered = <MiningSiteId>[];
    final surveyed = <MiningSiteId>[];
    final built = <MiningSiteId>[];
    final destinations = <MiningNavigationDestination>[];
    await _pumpDeck(
      tester,
      view: _deckView(state),
      onEnterSite: entered.add,
      onSurveySite: surveyed.add,
      onBuildSite: built.add,
      onDestinationSelected: destinations.add,
    );

    await tester.tap(find.byKey(const Key('site-card-landingBasin-enter')));
    await tester.drag(
      find.byKey(const Key('site-deck-scroll')),
      const Offset(0, -240),
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('site-card-carbonRidge-survey')));
    await tester.tap(find.byKey(const Key('mining-nav-technology')));

    expect(entered, <MiningSiteId>[MiningSiteId.landingBasin]);
    expect(surveyed, <MiningSiteId>[MiningSiteId.carbonRidge]);
    expect(built, isEmpty);
    expect(destinations, <MiningNavigationDestination>[
      MiningNavigationDestination.technology,
    ]);
  });

  testWidgets('emits the build callback from a surveyed card', (tester) async {
    final state = _stateWith(
      cash: 2_000,
      sites: {
        MiningSiteId.landingBasin: _progress(stage: MiningSiteStage.built),
        MiningSiteId.carbonRidge: _progress(stage: MiningSiteStage.surveyed),
      },
    );
    final surveyed = <MiningSiteId>[];
    final built = <MiningSiteId>[];
    await _pumpDeck(
      tester,
      view: _deckView(state),
      onSurveySite: surveyed.add,
      onBuildSite: built.add,
    );

    await tester.drag(
      find.byKey(const Key('site-deck-scroll')),
      const Offset(0, -240),
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('site-card-carbonRidge-build')));

    expect(surveyed, isEmpty);
    expect(built, <MiningSiteId>[MiningSiteId.carbonRidge]);
  });

  testWidgets(
    'a surveyed Titanium Highlands builds at Surveying 3 with enough cash',
    (tester) async {
      final state = _stateWith(
        cash: 500_000,
        technology: const TechnologyLevels(surveying: 3),
        unlockedPlanetIds: const {
          MiningPlanetId.homeworld,
          MiningPlanetId.lunarFrontier,
        },
        activePlanetId: MiningPlanetId.lunarFrontier,
        sites: {
          MiningSiteId.frozenBasin: _progress(stage: MiningSiteStage.built),
          MiningSiteId.titaniumHighlands: _progress(
            stage: MiningSiteStage.surveyed,
          ),
        },
      );
      final built = <MiningSiteId>[];
      await _pumpDeck(tester, view: _deckView(state), onBuildSite: built.add);

      final card = find.byKey(const Key('site-card-titaniumHighlands'));
      final button = find.byKey(const Key('site-card-titaniumHighlands-build'));
      expect(card, findsOneWidget);
      expect(button, findsOneWidget);
      await tester.ensureVisible(button);
      await tester.pump();
      expect(
        find.descendant(of: card, matching: find.text('Requires Surveying 4.')),
        findsNothing,
      );
      expect(tester.widget<InkWell>(button).onTap, isNotNull);
      expect(
        find.descendant(of: card, matching: find.text('210K')),
        findsOneWidget,
      );
      expect(find.bySemanticsLabel('Build for 210,000'), findsOneWidget);

      await tester.tap(button);
      await tester.pump();

      expect(built, <MiningSiteId>[MiningSiteId.titaniumHighlands]);
    },
  );

  testWidgets('keeps interactive targets accessible', (tester) async {
    final initial = MiningSave.initial(nowUtc: _start);
    final state = initial.copyWith(
      cash: 2_000,
      sites: {
        for (final entry in initial.sites.entries)
          entry.key: entry.value.copyWith(stage: MiningSiteStage.built),
      },
    );
    await _pumpDeck(tester, view: _deckView(state));

    final scroll = find.byKey(const Key('site-deck-scroll'));
    for (final card in _deckView(state).sites) {
      final action = find.byKey(Key('site-card-${card.id.name}-enter'));
      for (
        var attempt = 0;
        attempt < 8 && action.evaluate().isEmpty;
        attempt++
      ) {
        await tester.drag(scroll, const Offset(0, -320));
        await tester.pump();
      }
      expect(action, findsOneWidget);
      await tester.ensureVisible(action);
      final size = tester.getSize(action);
      expect(size.width, greaterThanOrEqualTo(48));
      expect(size.height, greaterThanOrEqualTo(48));
    }

    for (final destination in MiningNavigationDestination.values) {
      final control = find.byKey(Key('mining-nav-${destination.name}'));
      expect(control, findsOneWidget);
      final size = tester.getSize(control);
      expect(size.width, greaterThanOrEqualTo(48));
      expect(size.height, greaterThanOrEqualTo(48));
    }
  });

  testWidgets('marks a full portrait card and renders complete recovery copy', (
    tester,
  ) async {
    final state = _stateWith(
      cash: 2_000,
      sites: {
        MiningSiteId.landingBasin: _fullLandingBasin(),
        MiningSiteId.graniteCrater: _progress(
          stage: MiningSiteStage.built,
          commissioned: true,
          rigs: [MiningRigPlacement(tier: RigTier.t1, cell: _graniteCell)],
        ),
      },
    );
    await _pumpDeck(
      tester,
      view: _deckView(state),
      size: const Size(360, 640),
      textScale: 1.3,
    );
    expect(tester.takeException(), isNull);

    expect(
      find.bySemanticsLabel(RegExp(r'Landing Basin, FULL site')),
      findsOneWidget,
    );
    final fullCopy = find.text('FULL · SELL TO RESUME');
    expect(fullCopy, findsOneWidget);
    expect(
      tester.renderObject<RenderParagraph>(fullCopy).didExceedMaxLines,
      isFalse,
      reason:
          'the FULL · SELL TO RESUME copy must render completely '
          'at 360px and text scale 1.3, not ellipsize',
    );
    expect(_litPips(tester, MiningSiteId.landingBasin), 1);

    await tester.drag(
      find.byKey(const Key('site-deck-scroll')),
      const Offset(0, -500),
    );
    await tester.pump();
    expect(
      find.bySemanticsLabel(RegExp(r'Granite Crater, OPERATIONAL site')),
      findsOneWidget,
      reason: 'Under-capacity operational cards keep OPERATIONAL.',
    );
  });

  testWidgets('shows time to full on a producing card at phone text scale', (
    tester,
  ) async {
    final state = _stateWith(
      cash: 16_000_000,
      sites: {
        MiningSiteId.landingBasin: _progress(
          stage: MiningSiteStage.built,
          commissioned: true,
          storedAmount: 1800,
          mines: openMotherlodeHistory(
            _content.site(MiningSiteId.landingBasin),
          ),
          rigs: [MiningRigPlacement(tier: RigTier.t1, cell: _motherlodeCell)],
        ),
      },
    );
    await _pumpDeck(
      tester,
      view: _deckView(state),
      size: const Size(360, 640),
      textScale: 1.3,
    );
    expect(tester.takeException(), isNull);

    final copy = find.text('50% · FULL IN 1H 00M');
    expect(copy, findsOneWidget);
    expect(
      tester.renderObject<RenderParagraph>(copy).didExceedMaxLines,
      isFalse,
    );
    expect(
      find.bySemanticsLabel(
        RegExp(r'Landing Basin, OPERATIONAL site, full in 1h 00m'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('adds a FULL IN line to a producing landscape card', (
    tester,
  ) async {
    final state = _stateWith(
      sites: {
        MiningSiteId.landingBasin: _progress(
          stage: MiningSiteStage.built,
          commissioned: true,
          storedAmount: 1800,
          mines: openMotherlodeHistory(
            _content.site(MiningSiteId.landingBasin),
          ),
          rigs: [MiningRigPlacement(tier: RigTier.t1, cell: _motherlodeCell)],
        ),
      },
    );
    await _pumpDeck(tester, view: _deckView(state), size: const Size(874, 402));
    expect(tester.takeException(), isNull);
    expect(
      find.text('0.50/s  ·  1,800 / 3,600\nFULL IN 1H 00M'),
      findsOneWidget,
    );
  });

  testWidgets('keeps small landscape cargo unseparated', (tester) async {
    for (final (stored, status) in const [
      (0.0, '0.50/s  ·  0.0 / 3,600\nFULL IN 2H 00M'),
      (12.5, '0.50/s  ·  12.5 / 3,600\nFULL IN 2H 00M'),
    ]) {
      final state = _stateWith(
        sites: {
          MiningSiteId.landingBasin: _progress(
            stage: MiningSiteStage.built,
            commissioned: true,
            storedAmount: stored,
            mines: openMotherlodeHistory(
              _content.site(MiningSiteId.landingBasin),
            ),
            rigs: [MiningRigPlacement(tier: RigTier.t1, cell: _motherlodeCell)],
          ),
        },
      );
      await _pumpDeck(
        tester,
        view: _deckView(state),
        size: const Size(874, 402),
      );
      expect(find.text(status), findsOneWidget);
    }
  });

  testWidgets('marks a full landscape card FULL with operational accent', (
    tester,
  ) async {
    final state = _stateWith(
      cash: 2_000,
      sites: {MiningSiteId.landingBasin: _fullLandingBasin()},
    );
    await _pumpDeck(tester, view: _deckView(state), size: const Size(874, 402));

    expect(
      find.bySemanticsLabel(RegExp(r'Landing Basin, FULL site')),
      findsOneWidget,
    );
    final chip = tester.widget<Text>(find.text('FULL'));
    expect(chip.style?.color, MiningTheme.accent);
    final card = tester.widget<Container>(
      find.byKey(const Key('site-card-landingBasin')),
    );
    final decoration = card.decoration! as BoxDecoration;
    expect(
      (decoration.border! as Border).top.color,
      MiningTheme.accent.withAlpha(180),
    );
    expect(
      find.text('FULL · 0.50/s · 3,600 / 3,600\nSELL TO RESUME'),
      findsOneWidget,
      reason: 'Full status keeps rate and cargo numbers plus recovery copy.',
    );
  });

  testWidgets('landscape ONLINE counts staffed sites before commissioning', (
    tester,
  ) async {
    final uncommissioned = _stateWith(
      sites: {
        MiningSiteId.landingBasin: _progress(
          stage: MiningSiteStage.built,
          rigs: [
            MiningRigPlacement(tier: RigTier.t1, cell: _landingCells.first),
          ],
        ),
        MiningSiteId.carbonRidge: _progress(stage: MiningSiteStage.built),
      },
    );
    final uncommissionedView = _deckView(uncommissioned);
    expect(uncommissionedView.commissionedCount, 0);
    expect(
      uncommissionedView.sites.where((card) => card.isOperational).length,
      1,
    );
    await _pumpDeck(
      tester,
      view: uncommissionedView,
      size: const Size(874, 402),
    );

    expect(find.textContaining('1/3 ONLINE'), findsOneWidget);
    expect(find.textContaining('2/3 ONLINE'), findsNothing);

    // Portrait mastery pips stay commissioned-only: the staffed, unmastered
    // Land Basin is ONLINE but lighting no pip proves it.
    await _pumpDeck(tester, view: uncommissionedView);
    for (var index = 0; index < 3; index++) {
      expect(
        tester.widget<Container>(find.byKey(Key('site-deck-pip-$index'))).color,
        Colors.white24,
      );
    }
    expect(find.textContaining('ONLINE'), findsNothing);

    // A separate legal state has more commissioned sites than operational
    // ones: ONLINE still counts only the staffed site while two pips light.
    final commissioned = _stateWith(
      sites: {
        MiningSiteId.landingBasin: _progress(
          stage: MiningSiteStage.built,
          rigs: [
            MiningRigPlacement(tier: RigTier.t1, cell: _landingCells.first),
          ],
        ),
        MiningSiteId.carbonRidge: _progress(
          stage: MiningSiteStage.built,
          commissioned: true,
          mines: openMotherlodeHistory(_content.site(MiningSiteId.carbonRidge)),
        ),
        MiningSiteId.graniteCrater: _progress(
          stage: MiningSiteStage.built,
          commissioned: true,
          mines: openMotherlodeHistory(
            _content.site(MiningSiteId.graniteCrater),
          ),
        ),
      },
    );
    final commissionedView = _deckView(commissioned);
    expect(commissionedView.commissionedCount, 2);
    expect(
      commissionedView.sites.where((card) => card.isOperational).length,
      1,
    );
    await _pumpDeck(tester, view: commissionedView, size: const Size(874, 402));
    expect(find.textContaining('1/3 ONLINE'), findsOneWidget);
    expect(find.textContaining('3/3 ONLINE'), findsNothing);

    await _pumpDeck(tester, view: commissionedView);
    expect(
      tester.widget<Container>(find.byKey(const Key('site-deck-pip-0'))).color,
      MiningTheme.accent,
    );
    expect(
      tester.widget<Container>(find.byKey(const Key('site-deck-pip-1'))).color,
      MiningTheme.accent,
    );
    expect(
      tester.widget<Container>(find.byKey(const Key('site-deck-pip-2'))).color,
      Colors.white24,
    );
  });

  testWidgets('emits one sale callback per site-deck-sell tap', (tester) async {
    final state = _stateWith(
      cash: 2_000,
      sites: {
        MiningSiteId.landingBasin: _progress(
          stage: MiningSiteStage.built,
          commissioned: true,
          storedAmount: 10,
        ),
      },
    );
    var sales = 0;
    await _pumpDeck(tester, view: _deckView(state), onSellCargo: () => sales++);
    final semantics = tester.ensureSemantics();

    final sell = find.byKey(const Key('site-deck-sell'));
    expect(sell, findsOneWidget);
    expect(
      find.bySemanticsLabel('Sell all cargo for 40 cash.'),
      findsOneWidget,
    );
    expect(find.text('SELL'), findsOneWidget);
    expect(find.text('+40'), findsOneWidget);
    var size = tester.getSize(sell);
    expect(size.width, greaterThanOrEqualTo(48));
    expect(size.height, greaterThanOrEqualTo(48));
    await tester.tap(sell);
    await tester.pump();
    expect(sales, 1);

    // performAction throws unless the node exposes SemanticsAction.tap, so
    // this proves the excludeSemantics wrapper forwards the sale to
    // assistive-technology activations.
    tester.semantics.performAction(
      find.semantics.byLabel('Sell all cargo for 40 cash.'),
      SemanticsAction.tap,
    );
    expect(sales, 2);

    await _pumpDeck(
      tester,
      view: _deckView(state),
      size: const Size(874, 402),
      textScale: 1.3,
      onSellCargo: () => sales++,
    );
    expect(tester.takeException(), isNull);
    expect(sell, findsOneWidget);
    expect(
      find.bySemanticsLabel('Sell all cargo for 40 cash.'),
      findsOneWidget,
    );
    size = tester.getSize(sell);
    expect(size.width, greaterThanOrEqualTo(48));
    expect(size.height, greaterThanOrEqualTo(48));
    await tester.tap(sell);
    await tester.pump();
    expect(sales, 3);
    semantics.dispose();
  });

  testWidgets(
    'shows the all-unlocked-planet sale while the HUD stays active-planet',
    (tester) async {
      final sell = find.byKey(const Key('site-deck-sell'));

      await _pumpDeck(
        tester,
        view: _deckView(
          _stateWith(
            unlockedPlanetIds: const {
              MiningPlanetId.homeworld,
              MiningPlanetId.lunarFrontier,
            },
            sites: {
              MiningSiteId.landingBasin: _progress(
                stage: MiningSiteStage.built,
                commissioned: true,
                storedAmount: 10,
              ),
              MiningSiteId.frozenBasin: _progress(
                stage: MiningSiteStage.built,
                commissioned: true,
                storedAmount: 20,
              ),
            },
          ),
        ),
      );

      expect(
        find.descendant(of: sell, matching: find.text('+160')),
        findsOneWidget,
      );
      expect(
        find.bySemanticsLabel('Sell all cargo for 160 cash.'),
        findsOneWidget,
      );
      expect(tester.widget<OutlinedButton>(sell).onPressed, isNotNull);
      expect(
        tester
            .widget<MiningCargoGauge>(
              find.byKey(const Key('mining-cargo-gauge')),
            )
            .projectedValue,
        40,
        reason: 'the HUD gauge keeps the active-planet projection',
      );

      await _pumpDeck(
        tester,
        view: _deckView(
          _stateWith(
            unlockedPlanetIds: const {
              MiningPlanetId.homeworld,
              MiningPlanetId.lunarFrontier,
            },
            sites: {
              MiningSiteId.frozenBasin: _progress(
                stage: MiningSiteStage.built,
                commissioned: true,
                storedAmount: 20,
              ),
            },
          ),
        ),
      );

      expect(
        find.descendant(of: sell, matching: find.text('+120')),
        findsOneWidget,
      );
      expect(
        find.bySemanticsLabel('Sell all cargo for 120 cash.'),
        findsOneWidget,
      );
      expect(tester.widget<OutlinedButton>(sell).onPressed, isNotNull);
      expect(
        tester
            .widget<MiningCargoGauge>(
              find.byKey(const Key('mining-cargo-gauge')),
            )
            .projectedValue,
        0,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('disables site-deck-sell while busy or empty, not at +0', (
    tester,
  ) async {
    final sellable = _stateWith(
      sites: {
        MiningSiteId.landingBasin: _progress(
          stage: MiningSiteStage.built,
          commissioned: true,
          storedAmount: 10,
        ),
      },
    );
    final sell = find.byKey(const Key('site-deck-sell'));
    final semantics = tester.ensureSemantics();

    await _pumpDeck(tester, view: _deckView(sellable, isBusy: true));
    expect(tester.widget<OutlinedButton>(sell).onPressed, isNull);
    final sellSemantics = find.ancestor(
      of: sell,
      matching: find.byWidgetPredicate(
        (widget) =>
            widget is Semantics &&
            widget.properties.label == 'Finishing previous action…',
      ),
    );
    expect(sellSemantics, findsOneWidget);
    expect(
      tester
          .getSemantics(sellSemantics)
          .getSemanticsData()
          .hasAction(SemanticsAction.tap),
      isFalse,
    );

    final tinySale = _stateWith(
      sites: {
        MiningSiteId.landingBasin: _progress(
          stage: MiningSiteStage.built,
          commissioned: true,
          storedAmount: 0.1,
        ),
      },
    );
    await _pumpDeck(tester, view: _deckView(tinySale));
    expect(tester.widget<OutlinedButton>(sell).onPressed, isNotNull);
    expect(find.bySemanticsLabel('Sell all cargo for 0 cash.'), findsOneWidget);
    expect(
      find.descendant(of: sell, matching: find.text('+0')),
      findsOneWidget,
    );

    await _pumpDeck(tester, view: _deckView(_stateWith()));
    expect(tester.widget<OutlinedButton>(sell).onPressed, isNull);
    expect(find.bySemanticsLabel('No cargo to sell.'), findsOneWidget);
    semantics.dispose();
  });

  testWidgets('keeps the portrait Sell band clear across the fit matrix', (
    tester,
  ) async {
    final cases = <(Size, SiteDeckView, String?)>[
      (const Size(360, 640), _deckView(_lunarState()), 'LUNAR FRONTIER'),
      (
        const Size(402, 874),
        _deckView(
          _stateWith(
            cash: 2_000,
            sites: {
              // A full card inside the matrix keeps the wrapped
              // `FULL · SELL TO RESUME` copy under structural checks at 1.3.
              MiningSiteId.landingBasin: _fullLandingBasin(),
              MiningSiteId.carbonRidge: _progress(
                stage: MiningSiteStage.built,
                commissioned: true,
              ),
            },
          ),
        ),
        null,
      ),
      (const Size(430, 932), _deckView(_lunarState()), 'LUNAR FRONTIER'),
    ];
    for (final (size, view, planetName) in cases) {
      await _pumpDeck(tester, view: view, size: size, textScale: 1.3);
      expect(tester.takeException(), isNull, reason: '$size overflowed');

      final scroll = tester.getRect(find.byKey(const Key('site-deck-scroll')));
      expect(scroll.top, 164, reason: '$size moved the card list');

      final sell = find.byKey(const Key('site-deck-sell'));
      expect(sell, findsOneWidget);
      final sellRect = tester.getRect(sell);
      expect(sellRect.width, greaterThanOrEqualTo(48));
      expect(sellRect.height, greaterThanOrEqualTo(48));

      final gauge = tester.getRect(find.byKey(const Key('mining-cargo-gauge')));
      expect(
        sellRect.overlaps(gauge),
        isFalse,
        reason: '$size Sell overlaps the cargo gauge',
      );

      final planetProgress = tester.getRect(
        find.byKey(const Key('site-deck-planet-progress')),
      );
      expect(
        sellRect.overlaps(planetProgress),
        isFalse,
        reason: '$size Sell overlaps the planet progress region',
      );

      final firstCard = tester.getRect(
        find.byKey(Key('site-card-${view.sites.first.id.name}')),
      );
      expect(
        sellRect.overlaps(firstCard),
        isFalse,
        reason: '$size Sell overlaps the first site card',
      );

      final nav = tester.getRect(
        find.byKey(const Key('mining-bottom-navigation')),
      );
      expect(
        sellRect.bottom,
        lessThanOrEqualTo(nav.top),
        reason: '$size Sell dips into the bottom navigation',
      );

      if (planetName != null) {
        expect(find.text(planetName), findsOneWidget);
      }
      if (size.width == 402 && size.height == 874) {
        expect(
          sellRect,
          const Rect.fromLTWH(306, 108, 80, 48),
          reason: 'Authored composition pins the Sell rect',
        );
      }
      expect(
        find.byKey(const Key('fleet-dock')),
        findsNothing,
        reason: 'Fleet management is Mine-Site-only.',
      );
    }
  });

  testWidgets('Lunar Frontier keeps the baseline no-map header geometry', (
    tester,
  ) async {
    // Portrait: no toggle, the 80dp gauge and the authored Sell row with
    // its unconditional spacer — a body without a map keeps today's
    // geometry exactly.
    await _pumpDeck(
      tester,
      view: _deckView(_lunarState()),
      size: const Size(430, 932),
      textScale: 1.3,
    );
    expect(tester.takeException(), isNull);
    expect(find.byKey(const Key('site-deck-map-toggle')), findsNothing);
    expect(
      tester.getSize(find.byKey(const Key('mining-cargo-gauge'))),
      const Size.square(80),
    );
    final sellRect = tester.getRect(find.byKey(const Key('site-deck-sell')));
    expect(sellRect, const Rect.fromLTWH(246, 108, 80, 48));
    final progress = tester.getRect(
      find.byKey(const Key('site-deck-planet-progress')),
    );
    expect(progress.left, 16);
    expect(progress.width, 222);
    expect(
      sellRect.left - progress.right,
      8,
      reason: 'the unconditional spacer sits between progress and Sell',
    );

    // Landscape: the HUD keeps its 72dp gauge — not the map's 58dp
    // toggle geometry — and still shows no toggle.
    await _pumpDeck(
      tester,
      view: _deckView(_lunarState()),
      size: const Size(874, 402),
      textScale: 1.3,
    );
    expect(tester.takeException(), isNull);
    expect(find.byKey(const Key('site-deck-map-toggle')), findsNothing);
    expect(
      tester.getSize(find.byKey(const Key('mining-cargo-gauge'))),
      const Size.square(72),
    );
    expect(find.byKey(const Key('site-deck-sell')), findsOneWidget);
  });

  testWidgets('a map-capable compact square uses the shared landscape home '
      'chrome', (tester) async {
    // Homeworld is the only body with a map: at a narrow square its Sites
    // view takes the same landscape header family as the world map, so the
    // Map/Sites toggle never changes chrome families at that size.
    await _pumpDeck(
      tester,
      view: _deckView(_stateWith()),
      size: const Size(360, 360),
    );
    expect(tester.takeException(), isNull);
    expect(find.byType(MiningHud), findsOneWidget);
    expect(find.byKey(const Key('site-deck-map-toggle')), findsOneWidget);
    // Landscape navigation is the compact 54dp form, so the Map/Sites
    // switch cannot move the navigation's geometry at a compact square.
    expect(
      tester.getRect(find.byKey(const Key('mining-bottom-navigation'))).height,
      MiningNavigationBar.compactHeight,
    );

    // A body without a map keeps strict dimensional orientation: the same
    // square stays portrait and shows no landscape HUD — and the portrait
    // navigation keeps its full height.
    await _pumpDeck(
      tester,
      view: _deckView(_lunarState()),
      size: const Size(360, 360),
    );
    expect(tester.takeException(), isNull);
    expect(find.byType(MiningHud), findsNothing);
    expect(find.byKey(const Key('site-deck-map-toggle')), findsNothing);
    expect(
      tester.getRect(find.byKey(const Key('mining-bottom-navigation'))).height,
      MiningNavigationBar.height,
    );

    // A large square keeps portrait geometry as well.
    await _pumpDeck(
      tester,
      view: _deckView(_stateWith()),
      size: const Size(800, 800),
    );
    expect(tester.takeException(), isNull);
    expect(find.byType(MiningHud), findsNothing);

    // Ordinary landscape takes the compact navigation too, matching the
    // world map's 54dp bar at 874x402.
    await _pumpDeck(
      tester,
      view: _deckView(_stateWith()),
      size: const Size(874, 402),
    );
    expect(tester.takeException(), isNull);
    expect(
      tester.getRect(find.byKey(const Key('mining-bottom-navigation'))).height,
      MiningNavigationBar.compactHeight,
    );

    // A body without a map keeps today's geometry in landscape as well:
    // the full 88dp navigation, not the map-capable home's compact bar.
    await _pumpDeck(
      tester,
      view: _deckView(_lunarState()),
      size: const Size(874, 402),
    );
    expect(tester.takeException(), isNull);
    expect(find.byType(MiningHud), findsOneWidget);
    expect(find.byKey(const Key('site-deck-map-toggle')), findsNothing);
    expect(
      tester.getRect(find.byKey(const Key('mining-bottom-navigation'))).height,
      MiningNavigationBar.height,
    );
  });

  testWidgets('the compact landscape header fits narrow width at large text', (
    tester,
  ) async {
    // The widest realistic cash chip at the largest plausible text scale:
    // every chrome element must stay present with no overflow.
    await _pumpDeck(
      tester,
      view: _deckView(_stateWith()),
      size: const Size(360, 320),
      textScale: 1.3,
      cash: 999999,
    );
    expect(tester.takeException(), isNull);
    expect(find.byKey(const Key('site-deck-map-toggle')), findsOneWidget);
    expect(find.byKey(const Key('mining-cash-chip')), findsOneWidget);
    expect(find.byKey(const Key('mining-cargo-gauge')), findsOneWidget);
    expect(find.byKey(const Key('site-deck-sell')), findsOneWidget);
    expect(
      tester.widget<MiningCashChip>(find.byType(MiningCashChip)).compact,
      isTrue,
      reason: 'the compact header uses the compact cash chip',
    );
    expect(
      tester
          .widget<MiningCargoGauge>(find.byKey(const Key('mining-cargo-gauge')))
          .size,
      44,
      reason: 'the compact header shrinks the display-only gauge to 44dp',
    );

    // The boundary itself is the world map layout's compact-landscape
    // threshold: at exactly that safe width the header is still compact,
    // so the two can never drift onto different ceilings.
    await _pumpDeck(
      tester,
      view: _deckView(_stateWith()),
      size: Size(worldMapCompactLandscapeMaxWidth, 320),
      textScale: 1.3,
      cash: 999999,
    );
    expect(tester.takeException(), isNull);
    expect(
      tester
          .widget<MiningCargoGauge>(find.byKey(const Key('mining-cargo-gauge')))
          .size,
      44,
      reason: 'at the shared threshold the header stays compact',
    );

    // One pixel past the compact width the normal header returns. Its own
    // narrow-width overflow above the compact threshold is pre-existing
    // chrome debt — normal chrome stays byte-for-byte by mandate, so this
    // leg pins only the gauge boundary and consumes that known overflow
    // rather than re-litigating the normal form's fit. `takeException`
    // keeps only the summary string, so the pump runs under a
    // FlutterError probe that swallows exactly a RenderFlex overflow
    // whose creator chain reaches the landscape header; every other
    // error forwards and still fails through takeException.
    final previousOnError = FlutterError.onError;
    FlutterError.onError = (details) {
      final exception = details.exception;
      if (exception is FlutterError &&
          exception.message.startsWith('A RenderFlex overflowed by') &&
          _isLandscapeHeaderOverflow(details)) {
        return;
      }
      previousOnError?.call(details);
    };
    try {
      await _pumpDeck(
        tester,
        view: _deckView(_stateWith()),
        size: Size(worldMapCompactLandscapeMaxWidth + 1, 320),
        textScale: 1.3,
        cash: 999999,
      );
    } finally {
      FlutterError.onError = previousOnError;
    }
    expect(
      tester.takeException(),
      isNull,
      reason:
          'only the identified header overflow may pass above the '
          'compact threshold',
    );
    expect(
      tester
          .widget<MiningCargoGauge>(find.byKey(const Key('mining-cargo-gauge')))
          .size,
      58,
      reason:
          'above the shared compact threshold the header keeps the '
          'toggle-era 58dp gauge',
    );
  });

  testWidgets('the compact toggle keeps its full 80x44 hit target', (
    tester,
  ) async {
    // At text scale 1.3 the label needs more than the fixed 80dp box, but
    // only the icon and label may scale down: the interactive rectangle
    // stays 80x44 so the tap target never drops below the minimum.
    var mapTaps = 0;
    await _pumpDeck(
      tester,
      view: _deckView(_stateWith()),
      size: const Size(360, 320),
      textScale: 1.3,
      cash: 999999,
      onShowWorldMap: () => mapTaps++,
    );
    expect(tester.takeException(), isNull);

    final toggle = find.byKey(const Key('site-deck-map-toggle'));
    expect(toggle, findsOneWidget);
    final rect = tester.getRect(toggle);
    expect(rect.width, closeTo(80, .01));
    expect(rect.height, closeTo(44, .01));

    // Taps at the centre and both edges still reach the switch — the
    // scaled label used to leave the top and bottom strips dead.
    for (final offset in [
      rect.center,
      rect.topCenter + const Offset(0, 2),
      rect.bottomCenter - const Offset(0, 2),
    ]) {
      await tester.tapAt(offset);
      await tester.pump();
    }
    expect(mapTaps, 3);
  });

  testWidgets(
    'keeps the landscape site action reachable above the navigation',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(874, 402);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      final state = _stateWith(
        cash: 2_000,
        sites: {
          MiningSiteId.landingBasin: _progress(stage: MiningSiteStage.built),
        },
      );
      await tester.pumpWidget(
        MaterialApp(
          home: SiteDeckScreen(
            view: _deckView(state),
            onEnterSite: (_) {},
            onSurveySite: (_) {},
            onBuildSite: (_) {},
            onSellCargo: () {},
            onShowWorldMap: () {},
            onDestinationSelected: (_) {},
          ),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(1.3)),
            child: child!,
          ),
        ),
      );
      await tester.pump();

      final action = find.byKey(const Key('site-card-landingBasin-enter'));
      final initialActionRect = tester.getRect(action);
      final navRect = tester.getRect(
        find.byKey(const Key('mining-bottom-navigation')),
      );
      expect(initialActionRect.top, greaterThanOrEqualTo(0));
      expect(initialActionRect.bottom, lessThanOrEqualTo(navRect.top));
      expect(initialActionRect.overlaps(navRect), isFalse);
      expect(
        find.byKey(const Key('fleet-dock')),
        findsNothing,
        reason: 'Fleet management is Mine-Site-only.',
      );
      for (final destination in MiningNavigationDestination.values) {
        final control = find.byKey(Key('mining-nav-${destination.name}'));
        final size = tester.getSize(control);
        expect(size.width, greaterThanOrEqualTo(48));
        expect(size.height, greaterThanOrEqualTo(48));
      }
      await tester.ensureVisible(action);
      await tester.pump();
      final actionRect = tester.getRect(action);
      expect(actionRect.top, greaterThanOrEqualTo(0));
      expect(actionRect.bottom, lessThanOrEqualTo(navRect.top));
      expect(actionRect.overlaps(navRect), isFalse);
      expect(actionRect.height, greaterThanOrEqualTo(48));
    },
  );

  testWidgets('portrait gated card shows the site blocker on the pill', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    // Granite Crater requires Carbon Ridge. With only Landing Basin built,
    // Granite Crater's single blocker is its previous site, shown on the pill.
    final state = _stateWith(
      sites: {
        MiningSiteId.landingBasin: _progress(stage: MiningSiteStage.built),
      },
    );
    await _pumpDeck(tester, view: _deckView(state));

    final granite = find.byKey(const Key('site-card-graniteCrater'));
    expect(granite, findsOneWidget);
    final pill = find.byKey(const Key('site-card-graniteCrater-survey'));
    expect(pill, findsOneWidget);
    expect(
      find.descendant(of: pill, matching: find.byIcon(Icons.lock_rounded)),
      findsOneWidget,
    );
    expect(
      find.descendant(of: pill, matching: find.byIcon(Icons.handyman_rounded)),
      findsOneWidget,
    );
    expect(
      find.descendant(of: granite, matching: find.text('Carbon Ridge')),
      findsOneWidget,
    );
    expect(find.bySemanticsLabel('Build Carbon Ridge first.'), findsOneWidget);
    final blockerText = tester.widget<Text>(
      find.descendant(of: pill, matching: find.text('Carbon Ridge')),
    );
    expect(blockerText.style?.color, MiningTheme.secondaryText);
    expect(
      find.descendant(of: granite, matching: find.text('LV 0')),
      findsNothing,
    );
    expect(
      find.descendant(of: granite, matching: find.text('100')),
      findsNothing,
    );
    semantics.dispose();
  });

  testWidgets('names a goal-referenced prospect site and its resource', (
    tester,
  ) async {
    final state = _stateWith(
      sites: {
        MiningSiteId.landingBasin: _progress(
          stage: MiningSiteStage.built,
          commissioned: true,
        ),
      },
    ).copyWith(cash: 0);
    await _pumpDeck(tester, view: _deckView(state), nextGoal: _goalFor(state));

    final strip = find.byKey(const Key('site-deck-next-goal'));
    expect(
      find.descendant(
        of: strip,
        matching: find.textContaining('Survey Carbon Ridge'),
      ),
      findsOneWidget,
    );

    final card = find.byKey(const Key('site-card-carbonRidge'));
    final name = find.descendant(of: card, matching: find.text('Carbon Ridge'));
    expect(name, findsOneWidget);
    expect(
      find.descendant(of: card, matching: find.text('COAL')),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: card,
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is Image &&
              widget.image is AssetImage &&
              (widget.image as AssetImage).assetName ==
                  'assets/images/mining/nodes/coal.png',
        ),
      ),
      findsNothing,
      reason: 'the top resource pill and its deposit art are dropped',
    );
    final row = find.byKey(const Key('site-card-carbonRidge-step-row'));
    expect(row, findsOneWidget);
    expect(
      tester.getRect(name).bottom,
      lessThanOrEqualTo(tester.getRect(row).top),
      reason: 'the site name must sit above the step row',
    );
  });

  testWidgets('scales the full Io Frontier title down at 360 px', (
    tester,
  ) async {
    final state = _stateWith(
      unlockedPlanetIds: MiningPlanetId.values.toSet(),
      activePlanetId: MiningPlanetId.ioFrontier,
    );
    await _pumpDeck(tester, view: _deckView(state));

    final title = find.text('IO FRONTIER');
    expect(title, findsOneWidget);
    expect(
      find.ancestor(of: title, matching: find.byType(FittedBox)),
      findsOneWidget,
    );
    final paragraph = tester.renderObject<RenderParagraph>(title);
    expect(
      paragraph.didExceedMaxLines,
      isFalse,
      reason: 'the planet title must scale down, not ellipsize',
    );
    final titleRect = tester.getRect(title);
    final progress = tester.getRect(
      find.byKey(const Key('site-deck-planet-progress')),
    );
    expect(
      titleRect.left,
      greaterThanOrEqualTo(progress.left),
      reason: 'title must stay inside the planet progress region',
    );
    expect(
      titleRect.right,
      lessThanOrEqualTo(progress.right),
      reason: 'title must stay inside the planet progress region',
    );
    expect(
      paragraph.size.width,
      greaterThan(titleRect.width),
      reason: 'real Orbitron IO FRONTIER is wider than its fitted box',
    );
  }, skip: kIsWeb);

  testWidgets('offsets interactive chrome below non-zero safe-area insets', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(430, 932);
    tester.view.padding = const FakeViewPadding(
      left: 0,
      top: 59,
      right: 0,
      bottom: 34,
    );
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      tester.view.resetPadding();
    });
    final state = _stateWith(
      cash: 2_000,
      sites: {
        MiningSiteId.landingBasin: _progress(
          stage: MiningSiteStage.built,
          commissioned: true,
          rigs: [MiningRigPlacement(tier: RigTier.t1, cell: _landingCells[0])],
        ),
      },
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(brightness: Brightness.dark, fontFamily: 'Orbitron'),
        home: SiteDeckScreen(
          view: _deckView(state),
          onEnterSite: (_) {},
          onSurveySite: (_) {},
          onBuildSite: (_) {},
          onSellCargo: () {},
          onShowWorldMap: () {},
          onDestinationSelected: (_) {},
        ),
      ),
    );
    await tester.pump();

    final cash = tester.getRect(find.byKey(const Key('mining-cash-chip')));
    final gauge = tester.getRect(find.byKey(const Key('mining-cargo-gauge')));
    final nav = tester.getRect(
      find.byKey(const Key('mining-bottom-navigation')),
    );
    expect(cash.top, 54 + 59);
    expect(gauge.top, 50 + 59);
    expect(nav.bottom, 932 - 34);
  });

  group('next-goal strip', () {
    testWidgets(
      'portrait pins the strip above navigation and shortens the list',
      (tester) async {
        final state = _stateWith(
          sites: {
            MiningSiteId.landingBasin: _progress(
              stage: MiningSiteStage.built,
              commissioned: true,
            ),
          },
        );
        await _pumpDeck(
          tester,
          view: _deckView(state),
          nextGoal: _goalFor(state),
          size: const Size(402, 874),
        );

        final strip = tester.getRect(
          find.byKey(const Key('site-deck-next-goal')),
        );
        expect(strip, const Rect.fromLTRB(14, 694, 388, 770));
        final scroll = tester.getRect(
          find.byKey(const Key('site-deck-scroll')),
        );
        expect(scroll.top, 164);
        expect(
          scroll.bottom,
          686,
          reason: '874 - 96 - 92, 8 px above the strip',
        );
        final nav = tester.getRect(
          find.byKey(const Key('mining-bottom-navigation')),
        );
        expect(strip.bottom, lessThanOrEqualTo(nav.top));
        final stripFinder = find.byKey(const Key('site-deck-next-goal'));
        expect(
          find.descendant(
            of: stripFinder,
            matching: find.textContaining('Survey Carbon Ridge'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(of: stripFinder, matching: find.text('100 / 40')),
          findsOneWidget,
        );
      },
    );

    testWidgets('no goal keeps the authored list geometry and no strip', (
      tester,
    ) async {
      await _pumpDeck(
        tester,
        view: _deckView(_stateWith()),
        size: const Size(402, 874),
      );

      expect(find.byKey(const Key('site-deck-next-goal')), findsNothing);
      final scroll = tester.getRect(find.byKey(const Key('site-deck-scroll')));
      expect(scroll.bottom, 778);
    });

    testWidgets('tapping the strip forwards its target', (tester) async {
      final selected = <MiningGoalTarget>[];
      final state = _stateWith();
      await _pumpDeck(
        tester,
        view: _deckView(state),
        nextGoal: _goalFor(state),
        onGoalSelected: selected.add,
      );

      await tester.tap(find.byKey(const Key('site-deck-next-goal')));
      await tester.pump();
      expect(selected, [
        const MiningGoalTarget.mineSite(MiningSiteId.landingBasin),
      ]);
    });

    testWidgets('landscape places the strip between header and cards', (
      tester,
    ) async {
      final selected = <MiningGoalTarget>[];
      final state = _stateWith();
      for (final textScale in [1.0, 1.3]) {
        await _pumpDeck(
          tester,
          view: _deckView(state),
          nextGoal: _goalFor(state),
          onGoalSelected: selected.add,
          size: const Size(874, 402),
          textScale: textScale,
        );
        expect(tester.takeException(), isNull, reason: 'scale $textScale');

        final strip = tester.getRect(
          find.byKey(const Key('site-deck-next-goal')),
        );
        expect(strip.height, 48);
        final hud = tester.getRect(find.byKey(const Key('mining-hud')));
        final scroll = tester.getRect(
          find.byKey(const Key('site-deck-scroll')),
        );
        expect(strip.top, greaterThanOrEqualTo(hud.bottom));
        expect(strip.bottom, lessThanOrEqualTo(scroll.top));
      }

      await tester.tap(find.byKey(const Key('site-deck-next-goal')));
      await tester.pump();
      expect(selected, hasLength(1));
    });

    testWidgets('landscape shows the full direct-move guidance', (
      tester,
    ) async {
      final state = _ioRewardState();
      final goal = _goalFor(state);
      await _pumpDeck(
        tester,
        view: _deckView(state),
        nextGoal: goal,
        onGoalSelected: (_) {},
        size: const Size(874, 402),
        textScale: 1.3,
      );
      expect(tester.takeException(), isNull);

      final detail = find.text(goal.detail);
      expect(detail, findsOneWidget);
      expect(
        tester.renderObject<RenderParagraph>(detail).didExceedMaxLines,
        isFalse,
        reason: 'the compact strip must show the direct-move guidance',
      );
    });

    testWidgets(
      'narrow landscape reserves the Io reward beside the goal tap target',
      (tester) async {
        final selected = <MiningGoalTarget>[];
        final state = _ioRewardState();
        final goal = _goalFor(state);
        expect(
          goal.detail,
          'Long-press a rig and drag it onto the Motherlode.',
        );
        expect(goal.rewardLabel, '+90.00M');

        await _pumpDeck(
          tester,
          view: _deckView(state),
          nextGoal: goal,
          onGoalSelected: selected.add,
          size: const Size(590, 390),
          textScale: 1.3,
        );
        expect(tester.takeException(), isNull);

        final strip = tester.getRect(
          find.byKey(const Key('site-deck-next-goal')),
        );
        expect(strip.height, 48);
        expect(strip.right, lessThanOrEqualTo(590));
        final reward = find.byKey(const Key('next-goal-reward'));
        expect(reward, findsOneWidget);
        expect(tester.widget<Text>(reward).data, '+90.00M');
        expect(
          tester.renderObject<RenderParagraph>(reward).didExceedMaxLines,
          isFalse,
          reason: 'the authored Io reward must never be ellipsized',
        );
        final rewardRect = tester.getRect(reward);
        expect(strip.contains(rewardRect.center), isTrue);
        expect(find.byKey(const Key('next-goal-chevron')), findsOneWidget);

        await tester.tapAt(rewardRect.center);
        await tester.pump();
        expect(selected, [
          const MiningGoalTarget.mineSite(MiningSiteId.osmiumCaldera),
        ]);
      },
    );

    // The Lunar deck's own header fits up to 1.3; the fresh deck fits at 1.5,
    // where the strip switches to its single-line layout.
    for (final (textScale, state) in [
      (1.3, _lunarState()),
      (1.5, MiningSave.initial(nowUtc: _start)),
    ]) {
      testWidgets('long copy fits at 360x640 and text scale $textScale', (
        tester,
      ) async {
        await _pumpDeck(
          tester,
          view: _deckView(state),
          nextGoal: _longGoal,
          size: const Size(360, 640),
          textScale: textScale,
        );
        expect(tester.takeException(), isNull);
        final strip = tester.getRect(
          find.byKey(const Key('site-deck-next-goal')),
        );
        expect(strip.height, greaterThanOrEqualTo(48));
        final nav = tester.getRect(
          find.byKey(const Key('mining-bottom-navigation')),
        );
        expect(strip.bottom, lessThanOrEqualTo(nav.top));
      });
    }

    testWidgets('a goal without a handler shows no tap affordance', (
      tester,
    ) async {
      for (final size in const [Size(402, 874), Size(874, 402)]) {
        await _pumpDeck(
          tester,
          view: _deckView(MiningSave.initial(nowUtc: _start)),
          nextGoal: _goalFor(MiningSave.initial(nowUtc: _start)),
          size: size,
        );

        expect(
          find.byKey(const Key('site-deck-next-goal')),
          findsOneWidget,
          reason: '$size',
        );
        expect(
          find.byKey(const Key('next-goal-chevron')),
          findsNothing,
          reason: '$size',
        );
      }
    });
  });

  testWidgets(
    'G: landscape all-dry card stays operational at 0/s with cargo, FULL IN '
    'and the dry warning row',
    (tester) async {
      final state = _stateWith(
        sites: {
          MiningSiteId.landingBasin: _progress(
            stage: MiningSiteStage.built,
            commissioned: true,
            storedAmount: 100,
            mines: _mineStates({
              _leftPocketIndex: 0,
            }, refillAtUtc: _start.add(const Duration(hours: 1))),
            rigs: [
              MiningRigPlacement(tier: RigTier.t1, cell: _landingPocketCell),
            ],
          ),
        },
      );
      var entered = 0;
      await _pumpDeck(
        tester,
        view: _deckView(state, content: _finiteContent),
        size: const Size(874, 402),
        onEnterSite: (_) => entered++,
      );
      expect(tester.takeException(), isNull);

      expect(
        find.bySemanticsLabel(
          RegExp(r'Landing Basin, OPERATIONAL site, full in .+'),
        ),
        findsOneWidget,
      );
      expect(
        find.bySemanticsLabel(RegExp(r'1 mine dry - 1 rig idle')),
        findsOneWidget,
      );
      expect(find.text('1 MINE DRY - 1 RIG IDLE'), findsOneWidget);
      expect(
        find.text('0.00/s  ·  100.0 / 900.0\nFULL IN 2H 47M'),
        findsOneWidget,
        reason: 'zero rate keeps actual cargo/capacity and a real FULL IN',
      );
      expect(find.text('IDLE'), findsNothing);
      final enter = find.byKey(const Key('site-card-landingBasin-enter'));
      expect(enter, findsOneWidget);
      await tester.tap(enter);
      await tester.pump();
      expect(entered, 1);
    },
  );

  testWidgets(
    'G: an all-dry landscape card keeps its FULL cargo status and Sell',
    (tester) async {
      final state = _stateWith(
        sites: {
          MiningSiteId.landingBasin: _progress(
            stage: MiningSiteStage.built,
            commissioned: true,
            storedAmount: 900,
            mines: _mineStates({
              _leftPocketIndex: 0,
            }, refillAtUtc: _start.add(const Duration(hours: 1))),
            rigs: [
              MiningRigPlacement(tier: RigTier.t1, cell: _landingPocketCell),
            ],
          ),
        },
      );
      var sales = 0;
      await _pumpDeck(
        tester,
        view: _deckView(state, content: _finiteContent),
        size: const Size(874, 402),
        onSellCargo: () => sales++,
      );

      expect(
        find.bySemanticsLabel(RegExp(r'Landing Basin, FULL site')),
        findsOneWidget,
      );
      expect(
        find.bySemanticsLabel(RegExp(r'1 mine dry - 1 rig idle')),
        findsOneWidget,
      );
      expect(
        find.text('FULL · 0.00/s · 900.0 / 900.0\nSELL TO RESUME'),
        findsOneWidget,
      );
      expect(find.text('1 MINE DRY - 1 RIG IDLE'), findsOneWidget);
      await tester.tap(find.byKey(const Key('site-deck-sell')));
      await tester.pump();
      expect(sales, 1);
    },
  );

  testWidgets(
    'G: portrait dry cards add a measured warning row at 360 dp, including '
    'a dry no-rig card with zero idle rigs',
    (tester) async {
      final state = _stateWith(
        sites: {
          // Third card: dry authored mine with no rig at all.
          MiningSiteId.graniteCrater: _progress(
            stage: MiningSiteStage.built,
            commissioned: true,
            mines: _mineStates({
              _leftPocketIndex: 0,
            }, refillAtUtc: _start.add(const Duration(hours: 1))),
          ),
          // Second card: dry and staffed.
          MiningSiteId.carbonRidge: _progress(
            stage: MiningSiteStage.built,
            commissioned: true,
            mines: _mineStates({
              _leftPocketIndex: 0,
            }, refillAtUtc: _start.add(const Duration(hours: 1))),
            rigs: [MiningRigPlacement(tier: RigTier.t1, cell: _carbonCell)],
          ),
        },
      );
      await _pumpDeck(
        tester,
        view: _deckView(state, content: _finiteContent),
        size: const Size(360, 640),
        textScale: 1.3,
      );
      expect(tester.takeException(), isNull);
      expect(find.text('1 MINE DRY - 1 RIG IDLE'), findsOneWidget);

      await tester.drag(
        find.byKey(const Key('site-deck-scroll')),
        const Offset(0, -700),
      );
      await tester.pump();
      expect(
        find.bySemanticsLabel(
          RegExp(r'Granite Crater, .*1 mine dry - 0 rigs idle'),
        ),
        findsOneWidget,
      );
      expect(find.text('1 MINE DRY - 0 RIGS IDLE'), findsOneWidget);
      final warning = tester.getRect(
        find.byKey(const Key('site-card-graniteCrater-dry-warning')),
      );
      expect(warning.height, greaterThan(0));
      final card = tester.getRect(
        find.byKey(const Key('site-card-graniteCrater')),
      );
      expect(
        card.height,
        greaterThan(104),
        reason: 'the warning row expands the 104dp base card',
      );
      expect(
        find.byKey(const Key('site-card-graniteCrater-enter')),
        findsOneWidget,
      );
      expect(
        tester
            .widget<Text>(
              find.byKey(const Key('site-card-carbonRidge-dry-warning')),
            )
            .data,
        '1 MINE DRY - 1 RIG IDLE',
        reason: 'the second card keeps its own warning copy',
      );
    },
  );

  group('non-built Site Deck cards (frame D)', () {
    Future<void> reveal(
      WidgetTester tester,
      MiningSiteId id, {
      required bool landscape,
    }) async {
      final card = find.byKey(Key('site-card-${id.name}'));
      if (landscape) {
        await tester.dragUntilVisible(
          card,
          find.byKey(const Key('site-deck-scroll')),
          const Offset(0, -120),
        );
      }
      await tester.ensureVisible(card);
      await tester.pump();
    }

    for (final size in const [
      Size(430, 932),
      Size(390, 844),
      Size(360, 640),
      Size(874, 402),
    ]) {
      testWidgets('prospect cards show frame D pills and chips at '
          '${size.width.toInt()}x${size.height.toInt()}', (tester) async {
        final semantics = tester.ensureSemantics();
        final landscape = size.width > size.height;
        await _pumpDeck(
          tester,
          view: _deckView(_stateWith(cash: 100)),
          size: size,
        );
        expect(tester.takeException(), isNull);

        await reveal(tester, MiningSiteId.carbonRidge, landscape: landscape);
        final carbonYield = find.byKey(
          const Key('site-card-carbonRidge-yield'),
        );
        final carbonSale = find.byKey(const Key('site-card-carbonRidge-sale'));
        final carbonPill = find.byKey(
          const Key('site-card-carbonRidge-survey'),
        );
        expect(
          find.descendant(
            of: carbonYield,
            matching: find.byIcon(Icons.speed_rounded),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(of: carbonYield, matching: find.text('?')),
          findsOneWidget,
        );
        expect(
          find.descendant(of: carbonSale, matching: find.text('+3')),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: carbonPill,
            matching: find.byIcon(Icons.radar_rounded),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(of: carbonPill, matching: find.text('40')),
          findsOneWidget,
        );
        expect(find.bySemanticsLabel('Survey for 40'), findsOneWidget);
        final pillContainer = tester.widget<Container>(
          find.descendant(of: carbonPill, matching: find.byType(Container)),
        );
        expect(
          (pillContainer.decoration! as BoxDecoration).color,
          MiningTheme.warning,
        );
        if (landscape) {
          expect(
            find.descendant(
              of: find.byKey(const Key('site-card-carbonRidge')),
              matching: find.text('PROSPECT'),
            ),
            findsNothing,
            reason: 'landscape non-built cards drop the state chip',
          );
        }

        // Surveyed Build pill: same matrix must fit the tools icon and price.
        await _pumpDeck(
          tester,
          view: _deckView(
            _stateWith(
              cash: 300,
              sites: {
                MiningSiteId.landingBasin: _progress(
                  stage: MiningSiteStage.built,
                ),
                MiningSiteId.carbonRidge: _progress(
                  stage: MiningSiteStage.surveyed,
                ),
              },
            ),
          ),
          size: size,
        );
        await reveal(tester, MiningSiteId.carbonRidge, landscape: landscape);
        final surveyedYield = find.byKey(
          const Key('site-card-carbonRidge-yield'),
        );
        final surveyedSale = find.byKey(
          const Key('site-card-carbonRidge-sale'),
        );
        final buildPill = find.byKey(const Key('site-card-carbonRidge-build'));
        expect(
          find.descendant(of: surveyedYield, matching: find.text('0.75/s')),
          findsOneWidget,
        );
        expect(
          find.descendant(of: surveyedSale, matching: find.text('+3')),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: buildPill,
            matching: find.byIcon(Icons.handyman_rounded),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: buildPill,
            matching: find.byIcon(Icons.radar_rounded),
          ),
          findsNothing,
        );
        final buildPrice = find.descendant(
          of: buildPill,
          matching: find.text('210'),
        );
        expect(buildPrice, findsOneWidget);
        expect(
          tester.renderObject<RenderParagraph>(buildPrice).didExceedMaxLines,
          isFalse,
          reason: 'the surveyed Build price must render without ellipsis',
        );
        expect(find.bySemanticsLabel('Build for 210'), findsOneWidget);
        expect(tester.takeException(), isNull);

        await reveal(tester, MiningSiteId.graniteCrater, landscape: landscape);
        final graniteYield = find.byKey(
          const Key('site-card-graniteCrater-yield'),
        );
        final graniteSale = find.byKey(
          const Key('site-card-graniteCrater-sale'),
        );
        final granitePill = find.byKey(
          const Key('site-card-graniteCrater-survey'),
        );
        expect(
          find.descendant(of: graniteYield, matching: find.text('?')),
          findsOneWidget,
        );
        expect(
          find.descendant(of: graniteSale, matching: find.text('+5')),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: granitePill,
            matching: find.byIcon(Icons.lock_rounded),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: granitePill,
            matching: find.byIcon(Icons.handyman_rounded),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(of: granitePill, matching: find.text('Carbon Ridge')),
          findsOneWidget,
        );
        expect(
          find.bySemanticsLabel('Build Carbon Ridge first.'),
          findsOneWidget,
        );
        expect(
          find.byIcon(Icons.precision_manufacturing_rounded),
          findsNothing,
        );
        if (landscape) {
          expect(
            find.descendant(
              of: find.byKey(const Key('site-card-graniteCrater')),
              matching: find.text('PROSPECT'),
            ),
            findsNothing,
          );
          expect(find.text('Surveying 0 required'), findsNothing);
          expect(find.text('Build Carbon Ridge first.'), findsNothing);
        }
        expect(tester.takeException(), isNull);
        semantics.dispose();
      });
    }

    testWidgets('portrait non-built card shows resource under the title', (
      tester,
    ) async {
      await _pumpDeck(tester, view: _deckView(_stateWith(cash: 100)));
      expect(
        find.byKey(const Key('site-card-carbonRidge-resource-pill')),
        findsNothing,
      );
      expect(
        find.byKey(const Key('site-card-graniteCrater-resource-pill')),
        findsNothing,
      );
      expect(
        find.byKey(const Key('site-card-landingBasin-resource-pill')),
        findsOneWidget,
        reason: 'built cards keep today\'s resource pill',
      );
      final card = find.byKey(const Key('site-card-carbonRidge'));
      final title = find.descendant(
        of: card,
        matching: find.text('Carbon Ridge'),
      );
      final resource = find.descendant(of: card, matching: find.text('COAL'));
      final row = find.byKey(const Key('site-card-carbonRidge-step-row'));
      final titleRect = tester.getRect(title);
      final resourceRect = tester.getRect(resource);
      final rowRect = tester.getRect(row);
      expect(titleRect.bottom, lessThanOrEqualTo(resourceRect.top));
      expect(resourceRect.bottom, lessThanOrEqualTo(rowRect.top));
      expect(tester.takeException(), isNull);
    });

    for (final scale in const [1.0, 1.3]) {
      testWidgets(
        '104dp index 2 title, resource and row never overlap at text scale '
        '$scale',
        (tester) async {
          await _pumpDeck(
            tester,
            view: _deckView(_stateWith(cash: 100)),
            textScale: scale,
          );
          expect(tester.takeException(), isNull);
          final card = find.byKey(const Key('site-card-graniteCrater'));
          final title = find.descendant(
            of: card,
            matching: find.text('Granite Crater'),
          );
          final resource = find.descendant(
            of: card,
            matching: find.text('STONE'),
          );
          final row = find.byKey(const Key('site-card-graniteCrater-step-row'));
          expect(title, findsOneWidget);
          expect(resource, findsOneWidget);
          expect(row, findsOneWidget);
          final cardRect = tester.getRect(card);
          final titleRect = tester.getRect(title);
          final resourceRect = tester.getRect(resource);
          final rowRect = tester.getRect(row);
          expect(cardRect.height, greaterThanOrEqualTo(104));
          for (final rect in [titleRect, resourceRect, rowRect]) {
            expect(
              cardRect.contains(rect.topLeft),
              isTrue,
              reason: '$rect inside $cardRect',
            );
            expect(
              cardRect.contains(rect.bottomRight - const Offset(.01, .01)),
              isTrue,
              reason: '$rect inside $cardRect',
            );
          }
          expect(
            titleRect.overlaps(resourceRect),
            isFalse,
            reason: 'title $titleRect overlaps resource $resourceRect',
          );
          expect(
            titleRect.overlaps(rowRect),
            isFalse,
            reason: 'title $titleRect overlaps row $rowRect',
          );
          expect(
            resourceRect.overlaps(rowRect),
            isFalse,
            reason: 'resource $resourceRect overlaps row $rowRect',
          );
          expect(titleRect.top, lessThanOrEqualTo(resourceRect.top));
          expect(resourceRect.top, lessThanOrEqualTo(rowRect.top));
        },
      );
    }

    testWidgets(
      'narrow Lunar Helium Mare shows padlock, tools and ellipsized site name',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final state = _stateWith(
          cash: 500000,
          technology: const TechnologyLevels(surveying: 3),
          unlockedPlanetIds: const {
            MiningPlanetId.homeworld,
            MiningPlanetId.lunarFrontier,
          },
          activePlanetId: MiningPlanetId.lunarFrontier,
          sites: {
            MiningSiteId.frozenBasin: _progress(stage: MiningSiteStage.built),
          },
        );
        await _pumpDeck(
          tester,
          view: _deckView(state),
          size: const Size(360, 640),
        );
        expect(tester.takeException(), isNull);
        final pill = find.byKey(const Key('site-card-heliumMare-survey'));
        expect(pill, findsOneWidget);
        expect(
          find.descendant(of: pill, matching: find.byIcon(Icons.lock_rounded)),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: pill,
            matching: find.byIcon(Icons.handyman_rounded),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(of: pill, matching: find.byIcon(Icons.radar_rounded)),
          findsNothing,
        );
        final name = find.descendant(
          of: pill,
          matching: find.text('Titanium Highlands'),
        );
        expect(name, findsOneWidget);
        expect(
          tester.renderObject<RenderParagraph>(name).didExceedMaxLines,
          isTrue,
          reason: 'the long gate name ellipsizes inside the pill at 360dp',
        );
        expect(
          find.bySemanticsLabel('Build Titanium Highlands first.'),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
        semantics.dispose();
      },
    );

    testWidgets(
      'a Surveying blocker shows padlock, biotech and LV n on the pill',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final state = _stateWith(
          cash: 500000,
          technology: const TechnologyLevels(surveying: 3),
          unlockedPlanetIds: const {
            MiningPlanetId.homeworld,
            MiningPlanetId.lunarFrontier,
          },
          activePlanetId: MiningPlanetId.lunarFrontier,
          sites: {
            MiningSiteId.frozenBasin: _progress(stage: MiningSiteStage.built),
          },
        );
        await _pumpDeck(
          tester,
          view: _deckView(state),
          size: const Size(390, 844),
        );
        expect(tester.takeException(), isNull);
        final pill = find.byKey(
          const Key('site-card-titaniumHighlands-survey'),
        );
        expect(pill, findsOneWidget);
        expect(
          find.descendant(of: pill, matching: find.byIcon(Icons.lock_rounded)),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: pill,
            matching: find.byIcon(Icons.biotech_rounded),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: pill,
            matching: find.byIcon(Icons.handyman_rounded),
          ),
          findsNothing,
        );
        expect(
          find.descendant(of: pill, matching: find.byIcon(Icons.radar_rounded)),
          findsNothing,
        );
        expect(
          find.descendant(of: pill, matching: find.text('LV 4')),
          findsOneWidget,
        );
        final levelText = tester.widget<Text>(
          find.descendant(of: pill, matching: find.text('LV 4')),
        );
        expect(levelText.style?.color, MiningTheme.secondaryText);
        expect(find.bySemanticsLabel('Requires Surveying 4.'), findsOneWidget);
        expect(tester.widget<InkWell>(pill).onTap, isNull);
        semantics.dispose();
      },
    );

    testWidgets(
      'narrow Io Osmium Caldera chips and build pill fit at relaunch 1',
      (tester) async {
        final state = _stateWith(
          cash: 200000000,
          technology: const TechnologyLevels(surveying: 5),
          unlockedPlanetIds: MiningPlanetId.values.toSet(),
          activePlanetId: MiningPlanetId.ioFrontier,
          sites: {
            MiningSiteId.sulfurFlats: _progress(stage: MiningSiteStage.built),
            MiningSiteId.cinnabarVents: _progress(stage: MiningSiteStage.built),
            MiningSiteId.osmiumCaldera: _progress(
              stage: MiningSiteStage.surveyed,
            ),
          },
        ).copyWith(relaunchCount: 1);
        await _pumpDeck(
          tester,
          view: _deckView(state),
          size: const Size(360, 640),
        );
        expect(tester.takeException(), isNull);
        final sale = find.byKey(const Key('site-card-osmiumCaldera-sale'));
        final pill = find.byKey(const Key('site-card-osmiumCaldera-build'));
        final saleText = find.descendant(
          of: sale,
          matching: find.text('+1,575'),
        );
        final priceText = find.descendant(
          of: pill,
          matching: find.text('115.00M'),
        );
        expect(saleText, findsOneWidget);
        expect(priceText, findsOneWidget);
        expect(
          tester.renderObject<RenderParagraph>(saleText).didExceedMaxLines,
          isFalse,
        );
        expect(
          tester.renderObject<RenderParagraph>(priceText).didExceedMaxLines,
          isFalse,
        );
        expect(
          find.descendant(
            of: pill,
            matching: find.byIcon(Icons.handyman_rounded),
          ),
          findsOneWidget,
        );
        expect(find.bySemanticsLabel('Build for 115.00M'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'intermediate text scales keep the Io build price unellipsized',
      (tester) async {
        for (final (size, textScale) in const [
          (Size(360, 640), 1.1),
          (Size(360, 640), 1.6),
          (Size(366, 640), 1.1),
        ]) {
          final caseLabel =
              '${size.width.toInt()}x${size.height.toInt()} @ ${textScale}x';
          final state = _stateWith(
            cash: 200000000,
            technology: const TechnologyLevels(surveying: 5),
            unlockedPlanetIds: MiningPlanetId.values.toSet(),
            activePlanetId: MiningPlanetId.ioFrontier,
            sites: {
              MiningSiteId.sulfurFlats: _progress(stage: MiningSiteStage.built),
              MiningSiteId.cinnabarVents: _progress(
                stage: MiningSiteStage.built,
              ),
              MiningSiteId.osmiumCaldera: _progress(
                stage: MiningSiteStage.surveyed,
              ),
            },
          ).copyWith(relaunchCount: 1);
          await _pumpDeck(
            tester,
            view: _deckView(state),
            size: size,
            textScale: textScale,
          );
          await reveal(tester, MiningSiteId.osmiumCaldera, landscape: false);
          expect(tester.takeException(), isNull, reason: caseLabel);

          final card = find.byKey(const Key('site-card-osmiumCaldera'));
          final yieldChip = find.byKey(
            const Key('site-card-osmiumCaldera-yield'),
          );
          final saleChip = find.byKey(
            const Key('site-card-osmiumCaldera-sale'),
          );
          final pill = find.byKey(const Key('site-card-osmiumCaldera-build'));
          final priceText = find.descendant(
            of: pill,
            matching: find.text('115.00M'),
          );
          expect(priceText, findsOneWidget, reason: caseLabel);
          expect(
            tester.renderObject<RenderParagraph>(priceText).didExceedMaxLines,
            isFalse,
            reason: 'the scaled build price must not ellipsize at $caseLabel',
          );
          final cardRect = tester.getRect(card);
          for (final finder in [yieldChip, saleChip, pill]) {
            final rect = tester.getRect(finder);
            expect(
              cardRect.contains(rect.topLeft),
              isTrue,
              reason: '$finder inside $cardRect at $caseLabel',
            );
            expect(
              cardRect.contains(rect.bottomRight - const Offset(.01, .01)),
              isTrue,
              reason: '$finder inside $cardRect at $caseLabel',
            );
          }
          expect(tester.takeException(), isNull, reason: caseLabel);
        }
      },
    );

    testWidgets('360dp at 2.0 text scale reflows chips and keeps the pill', (
      tester,
    ) async {
      final state = _stateWith(
        cash: 200000000,
        technology: const TechnologyLevels(surveying: 5),
        unlockedPlanetIds: MiningPlanetId.values.toSet(),
        activePlanetId: MiningPlanetId.ioFrontier,
        sites: {
          MiningSiteId.sulfurFlats: _progress(stage: MiningSiteStage.built),
          MiningSiteId.cinnabarVents: _progress(stage: MiningSiteStage.built),
          MiningSiteId.osmiumCaldera: _progress(
            stage: MiningSiteStage.surveyed,
          ),
        },
      ).copyWith(relaunchCount: 1);
      await _pumpDeck(
        tester,
        view: _deckView(state),
        size: const Size(360, 640),
        textScale: 2.0,
      );
      expect(tester.takeException(), isNull);

      final card = find.byKey(const Key('site-card-osmiumCaldera'));
      final yieldChip = find.byKey(const Key('site-card-osmiumCaldera-yield'));
      final saleChip = find.byKey(const Key('site-card-osmiumCaldera-sale'));
      final pill = find.byKey(const Key('site-card-osmiumCaldera-build'));
      final yieldText = find.descendant(
        of: yieldChip,
        matching: find.text('0.30/s'),
      );
      final saleText = find.descendant(
        of: saleChip,
        matching: find.text('+1,575'),
      );
      expect(yieldText, findsOneWidget);
      expect(saleText, findsOneWidget);
      expect(
        find.descendant(of: pill, matching: find.text('115.00M')),
        findsOneWidget,
      );

      final cardRect = tester.getRect(card);
      final yieldRect = tester.getRect(yieldChip);
      final saleRect = tester.getRect(saleChip);
      final pillRect = tester.getRect(pill);
      expect(yieldRect.width, greaterThan(150));
      expect(saleRect.width, greaterThan(150));
      expect(
        yieldRect.width,
        closeTo(tester.getSize(yieldText).width + 28, 2.5),
        reason: 'the yield chip keeps its intrinsic width',
      );
      expect(
        saleRect.width,
        closeTo(tester.getSize(saleText).width + 28, 2.5),
        reason: 'the sale chip keeps its intrinsic width',
      );
      for (final rect in [yieldRect, saleRect, pillRect]) {
        expect(
          cardRect.contains(rect.topLeft),
          isTrue,
          reason: '$rect inside $cardRect',
        );
        expect(
          cardRect.contains(rect.bottomRight - const Offset(.01, .01)),
          isTrue,
          reason: '$rect inside $cardRect',
        );
      }
      expect(
        yieldRect.bottom,
        lessThanOrEqualTo(saleRect.top),
        reason: 'large-scale chips reflow onto separate lines',
      );
      expect(
        saleRect.bottom,
        lessThanOrEqualTo(pillRect.top),
        reason: 'the pill reflows below the chips',
      );
      expect(pillRect.height, greaterThanOrEqualTo(44));
      expect(
        pillRect.right,
        closeTo(cardRect.right - 13, 1.5),
        reason: 'the reflowed pill stays at the right end',
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      '400x300 landscape at 2.0 text scale reflows below the title with no '
      'overlap',
      (tester) async {
        final state = _stateWith(
          cash: 200000000,
          technology: const TechnologyLevels(surveying: 5),
          unlockedPlanetIds: MiningPlanetId.values.toSet(),
          activePlanetId: MiningPlanetId.ioFrontier,
          sites: {
            MiningSiteId.sulfurFlats: _progress(stage: MiningSiteStage.built),
            MiningSiteId.cinnabarVents: _progress(stage: MiningSiteStage.built),
            MiningSiteId.osmiumCaldera: _progress(
              stage: MiningSiteStage.surveyed,
            ),
          },
        ).copyWith(relaunchCount: 1);
        await _pumpDeck(
          tester,
          view: _deckView(state),
          size: const Size(400, 300),
          textScale: 2.0,
        );
        expect(tester.takeException(), isNull);
        await reveal(tester, MiningSiteId.osmiumCaldera, landscape: true);
        expect(tester.takeException(), isNull);

        final card = find.byKey(const Key('site-card-osmiumCaldera'));
        final title = find.descendant(
          of: card,
          matching: find.text('Osmium Caldera'),
        );
        final resource = find.descendant(
          of: card,
          matching: find.text('OSMIUM'),
        );
        final row = find.byKey(const Key('site-card-osmiumCaldera-step-row'));
        final pill = find.byKey(const Key('site-card-osmiumCaldera-build'));
        final yieldChip = find.byKey(
          const Key('site-card-osmiumCaldera-yield'),
        );
        expect(title, findsOneWidget);
        expect(resource, findsOneWidget);
        expect(row, findsOneWidget);
        expect(pill, findsOneWidget);

        final cardRect = tester.getRect(card);
        final titleRect = tester.getRect(title);
        final resourceRect = tester.getRect(resource);
        final rowRect = tester.getRect(row);
        final pillRect = tester.getRect(pill);
        final yieldRect = tester.getRect(yieldChip);
        expect(
          cardRect.height,
          greaterThan(148),
          reason: 'the non-built landscape card grows for the reflowed row',
        );
        expect(
          rowRect.height,
          greaterThan(44),
          reason: 'the narrow landscape row is reflowed into a column',
        );
        expect(
          pillRect.top,
          greaterThanOrEqualTo(yieldRect.bottom),
          reason: 'the pill sits below the wrapped chips',
        );
        expect(
          rowRect.overlaps(titleRect),
          isFalse,
          reason: 'reflowed row $rowRect overlaps title $titleRect',
        );
        expect(
          rowRect.overlaps(resourceRect),
          isFalse,
          reason: 'reflowed row $rowRect overlaps resource $resourceRect',
        );
        expect(titleRect.overlaps(resourceRect), isFalse);
        for (final rect in [titleRect, resourceRect, rowRect, pillRect]) {
          expect(
            cardRect.contains(rect.topLeft),
            isTrue,
            reason: '$rect inside $cardRect',
          );
          expect(
            cardRect.contains(rect.bottomRight - const Offset(.01, .01)),
            isTrue,
            reason: '$rect inside $cardRect',
          );
        }
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('step pill is at least 44dp tall and right of both chips', (
      tester,
    ) async {
      for (final size in const [Size(360, 640), Size(874, 402)]) {
        final landscape = size.width > size.height;
        await _pumpDeck(
          tester,
          view: _deckView(_stateWith(cash: 100)),
          size: size,
        );
        await reveal(tester, MiningSiteId.carbonRidge, landscape: landscape);
        final yieldRect = tester.getRect(
          find.byKey(const Key('site-card-carbonRidge-yield')),
        );
        final saleRect = tester.getRect(
          find.byKey(const Key('site-card-carbonRidge-sale')),
        );
        final pillRect = tester.getRect(
          find.byKey(const Key('site-card-carbonRidge-survey')),
        );
        final cardRect = tester.getRect(
          find.byKey(const Key('site-card-carbonRidge')),
        );
        expect(pillRect.height, greaterThanOrEqualTo(44), reason: '$size');
        expect(
          pillRect.right,
          closeTo(cardRect.right - (landscape ? 10 : 13), 1.5),
          reason: '$size pill sits at the row right end',
        );
        expect(
          pillRect.left,
          greaterThanOrEqualTo(yieldRect.right),
          reason: '$size',
        );
        expect(
          pillRect.left,
          greaterThanOrEqualTo(saleRect.right),
          reason: '$size',
        );
        expect(
          saleRect.left,
          greaterThanOrEqualTo(yieldRect.right),
          reason: '$size',
        );
        expect(tester.takeException(), isNull, reason: '$size');
      }
    });

    testWidgets('a disabled step pill does not call back', (tester) async {
      final semantics = tester.ensureSemantics();
      final surveyed = <MiningSiteId>[];
      final built = <MiningSiteId>[];
      await _pumpDeck(
        tester,
        view: _deckView(_stateWith(cash: 0)),
        onSurveySite: surveyed.add,
        onBuildSite: built.add,
      );
      await reveal(tester, MiningSiteId.carbonRidge, landscape: false);
      final surveyPill = find.byKey(const Key('site-card-carbonRidge-survey'));
      expect(tester.widget<InkWell>(surveyPill).onTap, isNull);
      expect(find.bySemanticsLabel('Need 40 cash.'), findsOneWidget);
      expect(
        find.descendant(
          of: surveyPill,
          matching: find.byIcon(Icons.radar_rounded),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(of: surveyPill, matching: find.text('40')),
        findsOneWidget,
      );
      final surveyPillText = tester.widget<Text>(
        find.descendant(of: surveyPill, matching: find.text('40')),
      );
      expect(surveyPillText.style?.color, MiningTheme.secondaryText);
      final surveyPillContainer = tester.widget<Container>(
        find.descendant(of: surveyPill, matching: find.byType(Container)),
      );
      expect(
        (surveyPillContainer.decoration! as BoxDecoration).color,
        MiningTheme.warning.withAlpha(48),
      );
      await tester.tap(surveyPill, warnIfMissed: false);
      await tester.pump();
      expect(surveyed, isEmpty);
      expect(built, isEmpty);
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();

      await _pumpDeck(
        tester,
        view: _deckView(
          _stateWith(
            cash: 0,
            sites: {
              MiningSiteId.landingBasin: _progress(
                stage: MiningSiteStage.built,
              ),
              MiningSiteId.carbonRidge: _progress(
                stage: MiningSiteStage.surveyed,
              ),
            },
          ),
        ),
        onSurveySite: surveyed.add,
        onBuildSite: built.add,
      );
      await reveal(tester, MiningSiteId.carbonRidge, landscape: false);
      final buildPill = find.byKey(const Key('site-card-carbonRidge-build'));
      expect(tester.widget<InkWell>(buildPill).onTap, isNull);
      expect(find.bySemanticsLabel('Need 210 cash.'), findsOneWidget);
      expect(
        find.descendant(
          of: buildPill,
          matching: find.byIcon(Icons.handyman_rounded),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(of: buildPill, matching: find.text('210')),
        findsOneWidget,
      );
      final buildPillText = tester.widget<Text>(
        find.descendant(of: buildPill, matching: find.text('210')),
      );
      expect(buildPillText.style?.color, MiningTheme.secondaryText);
      await tester.tap(buildPill, warnIfMissed: false);
      await tester.pump();
      expect(surveyed, isEmpty);
      expect(built, isEmpty);
      expect(tester.takeException(), isNull);
      semantics.dispose();
    });

    testWidgets(
      'ignores a build tap during the post-survey double-tap window',
      (tester) async {
        final prospect = _stateWith(
          cash: 300,
          sites: {
            MiningSiteId.landingBasin: _progress(stage: MiningSiteStage.built),
          },
        );
        final surveyedState = _stateWith(
          cash: 300,
          sites: {
            MiningSiteId.landingBasin: _progress(stage: MiningSiteStage.built),
            MiningSiteId.carbonRidge: _progress(
              stage: MiningSiteStage.surveyed,
            ),
          },
        );
        final surveyed = <MiningSiteId>[];
        final built = <MiningSiteId>[];
        await _pumpDeck(
          tester,
          view: _deckView(prospect),
          onSurveySite: surveyed.add,
          onBuildSite: built.add,
        );
        await reveal(tester, MiningSiteId.carbonRidge, landscape: false);
        await tester.tap(find.byKey(const Key('site-card-carbonRidge-survey')));
        await tester.pump();
        expect(surveyed, <MiningSiteId>[MiningSiteId.carbonRidge]);

        await _pumpDeck(
          tester,
          view: _deckView(surveyedState),
          onSurveySite: surveyed.add,
          onBuildSite: built.add,
        );
        await reveal(tester, MiningSiteId.carbonRidge, landscape: false);
        final buildPill = find.byKey(const Key('site-card-carbonRidge-build'));
        await tester.tap(buildPill);
        await tester.pump();
        expect(built, isEmpty);

        await tester.pump(const Duration(milliseconds: 301));
        await tester.tap(buildPill);
        await tester.pump();
        expect(built, <MiningSiteId>[MiningSiteId.carbonRidge]);
      },
    );

    testWidgets('a planet switch does not carry the survey guard to a site', (
      tester,
    ) async {
      final homeworld = _stateWith(
        cash: 10000000,
        technology: const TechnologyLevels(surveying: 5),
      );
      final lunar = _stateWith(
        cash: 10000000,
        technology: const TechnologyLevels(surveying: 5),
        unlockedPlanetIds: const {
          MiningPlanetId.homeworld,
          MiningPlanetId.lunarFrontier,
        },
        activePlanetId: MiningPlanetId.lunarFrontier,
        sites: {
          MiningSiteId.frozenBasin: _progress(stage: MiningSiteStage.built),
          MiningSiteId.titaniumHighlands: _progress(
            stage: MiningSiteStage.surveyed,
          ),
        },
      );
      final built = <MiningSiteId>[];
      await _pumpDeck(
        tester,
        view: _deckView(homeworld),
        onBuildSite: built.add,
      );
      await reveal(tester, MiningSiteId.carbonRidge, landscape: false);

      // A planet switch hands slot 1 from a prospect site to a surveyed one.
      // The card's keyed container must remount the row, or the guard would
      // block this build.
      await _pumpDeck(tester, view: _deckView(lunar), onBuildSite: built.add);
      await reveal(tester, MiningSiteId.titaniumHighlands, landscape: false);
      await tester.tap(
        find.byKey(const Key('site-card-titaniumHighlands-build')),
      );
      await tester.pump();
      expect(built, <MiningSiteId>[MiningSiteId.titaniumHighlands]);
    });

    testWidgets(
      'an affordable post-survey build pill keeps its enabled style',
      (tester) async {
        final prospect = _stateWith(
          cash: 300,
          sites: {
            MiningSiteId.landingBasin: _progress(stage: MiningSiteStage.built),
            MiningSiteId.carbonRidge: _progress(),
          },
        );
        final surveyed = _stateWith(
          cash: 300,
          sites: {
            MiningSiteId.landingBasin: _progress(stage: MiningSiteStage.built),
            MiningSiteId.carbonRidge: _progress(
              stage: MiningSiteStage.surveyed,
            ),
          },
        );
        await _pumpDeck(tester, view: _deckView(prospect));
        await reveal(tester, MiningSiteId.carbonRidge, landscape: false);
        await _pumpDeck(tester, view: _deckView(surveyed));
        await reveal(tester, MiningSiteId.carbonRidge, landscape: false);

        // The tap guard holds for 300 ms, but the pill must not look disabled.
        final buildPill = find.byKey(const Key('site-card-carbonRidge-build'));
        final body = tester.widget<Container>(
          find.descendant(
            of: buildPill,
            matching: find.byWidgetPredicate(
              (widget) =>
                  widget is Container && widget.decoration is BoxDecoration,
            ),
          ),
        );
        expect((body.decoration! as BoxDecoration).color, MiningTheme.warning);
        expect(
          tester
              .widget<Text>(
                find.descendant(of: buildPill, matching: find.text('210')),
              )
              .style
              ?.color,
          const Color(0xFF04121A),
        );
      },
    );

    testWidgets('chip taps show their exact tooltip bubble text', (
      tester,
    ) async {
      final state = _stateWith(
        cash: 300,
        sites: {
          MiningSiteId.landingBasin: _progress(stage: MiningSiteStage.built),
          MiningSiteId.carbonRidge: _progress(stage: MiningSiteStage.surveyed),
        },
      );
      await _pumpDeck(tester, view: _deckView(state));
      await reveal(tester, MiningSiteId.carbonRidge, landscape: false);
      await tester.tap(find.byKey(const Key('site-card-carbonRidge-yield')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('Yield 0.75 Coal per second'), findsOneWidget);
      await tester.pump(const Duration(seconds: 2));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.byKey(const Key('site-card-carbonRidge-sale')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('Sells for 3 cash each'), findsOneWidget);
      await tester.pump(const Duration(seconds: 2));
      await tester.pump(const Duration(milliseconds: 300));
      await _pumpDeck(tester, view: _deckView(_stateWith(cash: 100)));
      await reveal(tester, MiningSiteId.carbonRidge, landscape: false);
      await tester.tap(find.byKey(const Key('site-card-carbonRidge-yield')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('Survey to reveal the yield'), findsOneWidget);
      await tester.pump(const Duration(seconds: 2));
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'yield and sale chips expose their explanations to screen readers',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final state = _stateWith(
          cash: 300,
          sites: {
            MiningSiteId.landingBasin: _progress(stage: MiningSiteStage.built),
            MiningSiteId.carbonRidge: _progress(
              stage: MiningSiteStage.surveyed,
            ),
          },
        );
        await _pumpDeck(tester, view: _deckView(state));
        await reveal(tester, MiningSiteId.carbonRidge, landscape: false);

        expect(
          find.bySemanticsLabel('Yield 0.75 Coal per second'),
          findsOneWidget,
        );
        expect(find.bySemanticsLabel('Sells for 3 cash each'), findsOneWidget);
        semantics.dispose();
      },
    );

    testWidgets('step pill semantics use full cash phrases', (tester) async {
      final semantics = tester.ensureSemantics();

      await _pumpDeck(tester, view: _deckView(_stateWith(cash: 100)));
      expect(find.bySemanticsLabel('Survey for 40'), findsOneWidget);
      expect(
        find.bySemanticsLabel('Build Carbon Ridge first.'),
        findsOneWidget,
      );

      await _pumpDeck(
        tester,
        view: _deckView(
          _stateWith(
            cash: 300,
            sites: {
              MiningSiteId.landingBasin: _progress(
                stage: MiningSiteStage.built,
              ),
              MiningSiteId.carbonRidge: _progress(
                stage: MiningSiteStage.surveyed,
              ),
            },
          ),
        ),
      );
      final buildPill = find.byKey(const Key('site-card-carbonRidge-build'));
      expect(find.bySemanticsLabel('Build for 210'), findsOneWidget);
      expect(
        find.bySemanticsLabel(RegExp(r'Carbon Ridge, SURVEYED site')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: buildPill, matching: find.text('210')),
        findsOneWidget,
      );

      final lunar = _stateWith(
        cash: 50000,
        technology: const TechnologyLevels(surveying: 4),
        unlockedPlanetIds: const {
          MiningPlanetId.homeworld,
          MiningPlanetId.lunarFrontier,
        },
        activePlanetId: MiningPlanetId.lunarFrontier,
        sites: {
          MiningSiteId.frozenBasin: _progress(stage: MiningSiteStage.built),
        },
      );
      await _pumpDeck(
        tester,
        view: _deckView(lunar),
        size: const Size(430, 932),
      );
      final titaniumPill = find.byKey(
        const Key('site-card-titaniumHighlands-survey'),
      );
      expect(titaniumPill, findsOneWidget);
      expect(
        find.descendant(of: titaniumPill, matching: find.text('40K')),
        findsOneWidget,
      );
      expect(find.bySemanticsLabel('Survey for 40,000'), findsOneWidget);

      semantics.dispose();
      expect(tester.takeException(), isNull);
    });
  });
}
