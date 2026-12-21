import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:horologium/mining/mine_site_view.dart';
import 'package:horologium/mining/mining_content.dart';
import 'package:horologium/mining/mining_grid.dart';
import 'package:horologium/mining/mining_state.dart';
import 'package:horologium/mining/presentation/animated_mining_grid_visual_layer.dart';
import 'package:horologium/mining/presentation/mining_grid_map.dart';
import 'package:horologium/mining/presentation/mining_visuals.dart';
import 'package:horologium/mining/site_mining_layout.dart';

import '../../support/mining_grid_fixtures.dart';
import '../../support/mining_visual_frames.dart';

final _content = MiningContentRegistry.stellarMining();
final _start = DateTime.utc(2026, 8, 26, 12);

final _landing = _content.site(MiningSiteId.landingBasin);

/// Legal Surveying-0 Landing Basin cells, row-major.
final _deployableCells = deployableMiningCells(_landing);

/// The default rig cell: the first legal deploy cell, and the one resource it
/// uniquely mines.
final _defaultCell = _deployableCells.first;
final _minedDeposit = uniqueAdjacentDeposit(
  deposits: _landing.deposits,
  cell: _defaultCell,
)!;
final _minedIndex = _landing.deposits.indexOf(_minedDeposit);

/// Another Surveying-0 resource with slots and no rig on it.
final _unminedDeposit = _landing.deposits.firstWhere(
  (deposit) =>
      deposit != _minedDeposit &&
      deposit.size == 1 &&
      _landing.perimeterCellsByDeposit[deposit]!.isNotEmpty,
);
final _unminedIndex = _landing.deposits.indexOf(_unminedDeposit);

/// 40 HP on the default target, so one T1 tick is exactly 10 HP.
final _finiteContent = MiningContentRegistry.stellarMining(
  maxMineHp: {
    MiningSiteId.landingBasin: {_minedIndex: 40},
  },
);

/// Unlimited-pocket mechanics fixture: no HP or drain chrome.
final _unlimitedContent = MiningContentRegistry.stellarMining(
  maxMineHp: const {},
);

/// Two independent finite deposits, both reachable by one rig.
final _twoFiniteContent = MiningContentRegistry.stellarMining(
  maxMineHp: {
    MiningSiteId.landingBasin: {_minedIndex: 40, _unminedIndex: 80},
  },
);

/// A legal rig cell directly below its unique target resource.
final _belowTargetCell = _deployableCells.firstWhere((cell) {
  final target = uniqueAdjacentDeposit(deposits: _landing.deposits, cell: cell);
  return target != null && cell.y == target.y + target.size;
});

/// First authored perimeter cell matching a target relationship, independent
/// of list position or literal coordinates.
MiningGridCell _perimeterCellWhere(
  bool Function(MiningGridCell cell, MiningDepositDefinition deposit) matches,
) {
  for (final deposit in _landing.deposits) {
    for (final cell in _landing.perimeterCellsByDeposit[deposit]!) {
      if (matches(cell, deposit)) return cell;
    }
  }
  throw StateError('No authored perimeter cell matches the fixture.');
}

/// A legal rig cell directly beside an authored 1x1 resource, where the strike
/// midpoint sits only half a cell below the rig cell's top edge.
MiningGridCell _sideRigCell({required bool targetOnRight}) =>
    _perimeterCellWhere(
      (cell, deposit) =>
          deposit.size == 1 &&
          deposit.y == cell.y &&
          (targetOnRight ? cell.x == deposit.x - 1 : cell.x == deposit.x + 1),
    );

Key _depositKey(MiningDepositDefinition deposit) =>
    Key('landing-basin-deposit-${deposit.x}-${deposit.y}-${deposit.size}');

Key _damageKey(MiningGridCell cell) =>
    Key('landing-basin-damage-${cell.x}-${cell.y}');

String _damageText(WidgetTester tester, MiningGridCell cell) => tester
    .widget<Text>(
      find.descendant(
        of: find.byKey(_damageKey(cell)),
        matching: find.byType(Text),
      ),
    )
    .data!;

double _damageOpacity(WidgetTester tester, MiningGridCell cell) => tester
    .widget<Opacity>(
      find.descendant(
        of: find.byKey(_damageKey(cell)),
        matching: find.byType(Opacity),
      ),
    )
    .opacity;

Offset _damageTopLeft(WidgetTester tester, MiningGridCell cell) =>
    tester.getTopLeft(
      find.descendant(
        of: find.byKey(_damageKey(cell)),
        matching: find.byType(Text),
      ),
    );

/// Every legal Surveying-0 perimeter cell of the default target.
final _minedAdjacentCells = _deployableCells
    .where((cell) => _minedDeposit.isOrthogonallyAdjacent(cell))
    .toList();

/// Two legal perimeter cells of the default mined deposit.
final _sharedAdjacentCells = _minedAdjacentCells.take(2).toList();

/// First legal rig cell adjacent to [deposit].
MiningGridCell _firstAdjacentCell(MiningDepositDefinition deposit) =>
    _deployableCells
        .where((cell) => deposit.isOrthogonallyAdjacent(cell))
        .first;

List<MineProgress> _mines(Map<int, double> remainingHp) {
  final mines = [...MineProgress.pristineList];
  for (final entry in remainingHp.entries) {
    mines[entry.key] = MineProgress(
      remainingHp: entry.value,
      refillAtUtc: entry.value == 0
          ? _start.add(const Duration(hours: 1))
          : null,
      everExhausted: entry.value == 0,
    );
  }
  return mines;
}

/// Refilled exhaustion history for the first two authored mines of every band
/// before [openBands]; derives the indices from the authored band order.
List<MineProgress> _openedBandMines(MiningSiteDefinition site, int openBands) {
  final mines = [...MineProgress.pristineList];
  for (var band = 1; band < openBands; band++) {
    final previous = MiningBand.values[band - 1];
    final indices = [
      for (var index = 0; index < site.deposits.length; index++)
        if (bandForDeposit(site.deposits[index]) == previous) index,
    ];
    for (final index in indices.take(2)) {
      mines[index] = const MineProgress(everExhausted: true);
    }
  }
  return mines;
}

MineSiteView _view({
  RigTier rigTier = RigTier.t1,
  MiningGridCell? cell,
  bool withRig = true,
  List<(RigTier, MiningGridCell)> rigs = const [],
  MiningContentRegistry? content,
  double storedAmount = 0,
  List<MineProgress>? mines,
  int openBands = 1,
}) {
  final registry = content ?? _content;
  final placements = [
    if (rigs.isNotEmpty)
      ...rigs.map((entry) => MiningRigPlacement(tier: entry.$1, cell: entry.$2))
    else if (withRig)
      MiningRigPlacement(tier: rigTier, cell: cell ?? _defaultCell),
  ];
  final mineList = _openedBandMines(
    registry.site(MiningSiteId.landingBasin),
    openBands,
  );
  if (mines != null) {
    for (var index = 0; index < mines.length; index++) {
      mineList[index] = mines[index];
    }
  }
  final initial = MiningSave.initial(nowUtc: _start);
  final state = initial.copyWith(
    sites: {
      ...initial.sites,
      MiningSiteId.landingBasin: initial.sites[MiningSiteId.landingBasin]!
          .copyWith(
            stage: MiningSiteStage.built,
            commissioned: false,
            storedAmount: storedAmount,
            rigPlacements: placements,
            mines: mineList,
          ),
    },
  );
  return MineSiteView.from(
    state: state,
    content: registry,
    siteId: MiningSiteId.landingBasin,
    selectedBayId: null,
    isBusy: false,
  );
}

Future<void> _pumpLayer(
  WidgetTester tester, {
  RigTier rigTier = RigTier.t1,
  MiningGridCell? cell,
  bool withRig = true,
  List<(RigTier, MiningGridCell)> rigs = const [],
  int impactSequence = 0,
  int impactEpoch = 0,
  VoidCallback? onMiningImpact,
  bool reducedMotion = false,
  AssetBundle? assetBundle,
  int openBands = 1,
  double textScale = 1,
  MiningContentRegistry? content,
  double storedAmount = 0,
  List<MineProgress>? mines,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(430, 932);
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
  Widget home = AnimatedMiningGridVisualLayer(
    view: _view(
      rigTier: rigTier,
      cell: cell,
      withRig: withRig,
      rigs: rigs,
      content: content,
      storedAmount: storedAmount,
      mines: mines,
      openBands: openBands,
    ),
    frames: MiningDepositFrames.gold,
    impactSequence: impactSequence,
    impactEpoch: impactEpoch,
    onMiningImpact: onMiningImpact,
    reducedMotion: reducedMotion,
    cellSize: 56,
  );
  if (assetBundle != null) {
    home = DefaultAssetBundle(bundle: assetBundle, child: home);
  }
  await tester.pumpWidget(
    MaterialApp(
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: home,
    ),
  );
  await tester.pump();
}

/// Lets the layer's in-flight decode attempt actually settle before the next
/// step: each frame path resolves to the same completer the attempt is
/// driving, so precaching it here returns only after the codec delivered its
/// error or frame, and the trailing event turn lets the layer's Future.wait
/// continuation run its eviction/latch callbacks.
Future<void> _drainDecodes(WidgetTester tester) async {
  final context = tester.element(find.byType(AnimatedMiningGridVisualLayer));
  await tester.runAsync(() async {
    for (final path in MiningDepositFrames.gold.all) {
      final provider = AssetImage(path);
      await precacheImage(
        provider,
        context,
        onError: (error, stackTrace) {
          provider.evict(configuration: createLocalImageConfiguration(context));
        },
      );
    }
    await Future<void>.delayed(Duration.zero);
  });
}

Animation<double>? _depositOpacity(
  WidgetTester tester, [
  MiningDepositDefinition? deposit,
]) => tester
    .widget<Image>(
      find.descendant(
        of: find.byKey(_depositKey(deposit ?? _minedDeposit)),
        matching: find.byType(Image),
      ),
    )
    .opacity;

String _depositAsset(WidgetTester tester, [MiningDepositDefinition? deposit]) {
  final images = tester
      .widgetList<Image>(
        find.descendant(
          of: find.byKey(_depositKey(deposit ?? _minedDeposit)),
          matching: find.byType(Image),
        ),
      )
      .toList();
  expect(images, hasLength(1));
  final image = images.single.image;
  expect(image, isA<AssetImage>());
  return (image as AssetImage).assetName;
}

Key _robotKey(MiningGridCell cell) =>
    Key('landing-basin-robot-${cell.x}-${cell.y}');

Key _robotBodyKey(MiningGridCell cell) =>
    Key('landing-basin-robot-body-transform-${cell.x}-${cell.y}');

Key _robotArmKey(MiningGridCell cell) =>
    Key('landing-basin-robot-arm-transform-${cell.x}-${cell.y}');

Transform _robotFlipTransform(WidgetTester tester, MiningGridCell cell) =>
    tester.widget<Transform>(
      find.byKey(Key('landing-basin-robot-flip-${cell.x}-${cell.y}')),
    );

Transform _robotBodyTransform(WidgetTester tester, MiningGridCell cell) =>
    tester.widget<Transform>(find.byKey(_robotBodyKey(cell)));

Transform _robotArmTransform(WidgetTester tester, MiningGridCell cell) =>
    tester.widget<Transform>(find.byKey(_robotArmKey(cell)));

void main() {
  // The layer defers its first one-shot impact until the finite deposit frames
  // finish precaching, and readiness is tied only to actual Future.wait
  // completion (the deferral budget drops a stalled impact, it does not fire
  // it). In the fake-async test environment a cold image cache never decodes
  // those frames, so impact tests warm the finite frame set in real async via
  // [warmDepositFrames] before mounting the layer. Clearing the cache before
  // each test keeps non-impact tests cold and deterministic.
  setUp(() {
    imageCache.clear();
    imageCache.clearLiveImages();
  });

  test(
    'fixture opens the authored prerequisite mines, never the Motherlode',
    () {
      final mines = _openedBandMines(_landing, 4);
      expect(
        [
          for (var index = 0; index < mines.length; index++)
            if (mines[index].everExhausted) index,
        ],
        [0, 1, 6, 7, 10, 11],
      );
      expect(mines[13].isPristine, isTrue);
      expect(
        SiteMiningLayout.of(
          content: _content,
          site: _landing,
          progress: SiteProgress(
            stage: MiningSiteStage.built,
            commissioned: false,
            storedAmount: 0,
            rigPlacements: const [],
            mines: mines,
          ),
        ).openBands,
        4,
      );
    },
  );

  group('impact planning (cross-platform)', () {
    test('one mine exhausts while its neighbour keeps hitting', () {
      final otherCell = _firstAdjacentCell(_unminedDeposit);
      final previous = _view(
        content: _twoFiniteContent,
        mines: _mines({_minedIndex: 10, _unminedIndex: 80}),
        rigs: [(RigTier.t1, _defaultCell), (RigTier.t1, otherCell)],
      );
      final current = _view(
        content: _twoFiniteContent,
        mines: _mines({_minedIndex: 0, _unminedIndex: 70}),
        rigs: [(RigTier.t1, _defaultCell), (RigTier.t1, otherCell)],
      );
      final plan = planMiningImpact(previous: previous, current: current);

      expect(plan.exhaust, {_minedDeposit});
      expect(plan.strikes.keys, {_defaultCell, otherCell});
      expect(plan.strikes[_defaultCell]!.damage, 10);
      expect(plan.strikes[otherCell]!.damage, 10);
    });

    test('a replaced or moved rig cannot inherit the swing', () {
      final otherCell = _firstAdjacentCell(_unminedDeposit);
      final previous = _view(
        content: _twoFiniteContent,
        mines: _mines({_minedIndex: 40, _unminedIndex: 40}),
        rigs: [(RigTier.t1, _defaultCell), (RigTier.t1, otherCell)],
      );

      final replaced = _view(
        content: _twoFiniteContent,
        mines: _mines({_minedIndex: 30, _unminedIndex: 30}),
        rigs: [(RigTier.t2, _defaultCell), (RigTier.t1, otherCell)],
      );
      final replacedPlan = planMiningImpact(
        previous: previous,
        current: replaced,
      );
      expect(replacedPlan.strikes.keys, {otherCell});
      expect(replacedPlan.strikes[otherCell]!.damage, 10);

      final moved = _view(
        content: _twoFiniteContent,
        mines: _mines({_minedIndex: 30, _unminedIndex: 30}),
        rigs: [
          // The first rig moved away from its previous position.
          (
            RigTier.t1,
            _minedAdjacentCells.firstWhere((cell) => cell != _defaultCell),
          ),
          (RigTier.t1, otherCell),
        ],
      );
      final movedPlan = planMiningImpact(previous: previous, current: moved);
      expect(movedPlan.strikes.keys, isNot(contains(_defaultCell)));
      expect(movedPlan.strikes.keys, {otherCell});
    });

    test('apportions the final observed loss by previous drain rates', () {
      final rigs = [
        (RigTier.t1, _sharedAdjacentCells[0]),
        (RigTier.t2, _sharedAdjacentCells[1]),
      ];
      final previous = _view(
        content: _twoFiniteContent,
        mines: _mines({_minedIndex: 40}),
        rigs: rigs,
      );
      final current = _view(
        content: _twoFiniteContent,
        mines: _mines({_minedIndex: 0}),
        rigs: rigs,
      );
      final plan = planMiningImpact(previous: previous, current: current);

      expect(plan.exhaust, {_minedDeposit});
      expect(plan.strikes[_sharedAdjacentCells[0]]!.damage, 16);
      expect(plan.strikes[_sharedAdjacentCells[1]]!.damage, 24);
      expect(
        plan.strikes.values.map((strike) => strike.damage),
        everyElement(isNot(0)),
      );
    });
  });

  group('renderer-independent widget combinations', () {
    void useControlledFrames() {
      AnimatedMiningGridVisualLayer.debugTreatFramesAsReady = true;
      addTearDown(() {
        AnimatedMiningGridVisualLayer.debugTreatFramesAsReady = false;
      });
    }

    testWidgets('exhaust and hit assets play together for two deposits', (
      tester,
    ) async {
      useControlledFrames();
      final otherCell = _firstAdjacentCell(_unminedDeposit);
      final rigs = [(RigTier.t1, _defaultCell), (RigTier.t1, otherCell)];
      await _pumpLayer(
        tester,
        content: _twoFiniteContent,
        mines: _mines({_minedIndex: 10, _unminedIndex: 80}),
        rigs: rigs,
      );
      await _pumpLayer(
        tester,
        content: _twoFiniteContent,
        mines: _mines({_minedIndex: 0, _unminedIndex: 70}),
        rigs: rigs,
        impactSequence: 1,
      );
      await tester.pump(const Duration(milliseconds: 240));
      expect(_depositAsset(tester), MiningDepositFrames.gold.exhaust(1));
      expect(
        _depositAsset(tester, _unminedDeposit),
        MiningDepositFrames.gold.hit(1),
      );

      await tester.pump(const Duration(milliseconds: 230));
      expect(_damageText(tester, _defaultCell), '-10');
      expect(_damageText(tester, otherCell), '-10');
    });

    testWidgets('a damaged strike keeps its damage stage instead of hit art', (
      tester,
    ) async {
      useControlledFrames();
      await _pumpLayer(
        tester,
        content: _finiteContent,
        mines: _mines({_minedIndex: 30}),
      );
      await _pumpLayer(
        tester,
        content: _finiteContent,
        mines: _mines({_minedIndex: 20}),
        impactSequence: 1,
      );

      await tester.pump(const Duration(milliseconds: 240));
      expect(_depositAsset(tester), MiningDepositFrames.gold.stage(2));
    });

    testWidgets('a stage-4 exhaust never flashes the stage-3 beat', (
      tester,
    ) async {
      useControlledFrames();
      await _pumpLayer(
        tester,
        content: _finiteContent,
        mines: _mines({_minedIndex: 9}),
      );
      await _pumpLayer(
        tester,
        content: _finiteContent,
        mines: _mines({_minedIndex: 0}),
        impactSequence: 1,
      );

      expect(_depositAsset(tester), MiningDepositFrames.gold.stage(4));
      await tester.pump(const Duration(milliseconds: 240));
      expect(_depositAsset(tester), MiningDepositFrames.gold.stage(4));
      await tester.pump(const Duration(milliseconds: 230));
      expect(_depositAsset(tester), MiningDepositFrames.gold.stage(4));
    });

    testWidgets('a replaced rig rests while its neighbour keeps swinging', (
      tester,
    ) async {
      useControlledFrames();
      final otherCell = _firstAdjacentCell(_unminedDeposit);
      final rigs = [(RigTier.t1, _defaultCell), (RigTier.t1, otherCell)];
      await _pumpLayer(
        tester,
        content: _twoFiniteContent,
        mines: _mines({_minedIndex: 40, _unminedIndex: 40}),
        rigs: rigs,
      );
      await _pumpLayer(
        tester,
        content: _twoFiniteContent,
        mines: _mines({_minedIndex: 30, _unminedIndex: 30}),
        rigs: rigs,
        impactSequence: 1,
      );
      await tester.pump(const Duration(milliseconds: 240));

      await _pumpLayer(
        tester,
        content: _twoFiniteContent,
        mines: _mines({_minedIndex: 30, _unminedIndex: 30}),
        rigs: [(RigTier.t2, _defaultCell), (RigTier.t1, otherCell)],
        impactSequence: 1,
      );
      await tester.pump(const Duration(milliseconds: 230));

      expect(find.byKey(_damageKey(_defaultCell)), findsNothing);
      expect(find.byKey(_damageKey(otherCell)), findsOneWidget);
      expect(
        _robotArmTransform(tester, _defaultCell).transform.storage,
        equals(Matrix4.identity().storage),
        reason: 'a replaced rig must not inherit the active swing',
      );
      expect(
        _robotArmTransform(tester, otherCell).transform.storage,
        isNot(equals(Matrix4.identity().storage)),
        reason: 'the untouched rig keeps swinging',
      );
    });

    testWidgets('a moved rig rests while its neighbour keeps swinging', (
      tester,
    ) async {
      useControlledFrames();
      final otherCell = _firstAdjacentCell(_unminedDeposit);
      final movedCell = _minedAdjacentCells.firstWhere(
        (cell) => cell != _defaultCell,
      );
      final rigs = [(RigTier.t1, _defaultCell), (RigTier.t1, otherCell)];
      await _pumpLayer(
        tester,
        content: _twoFiniteContent,
        mines: _mines({_minedIndex: 40, _unminedIndex: 40}),
        rigs: rigs,
      );
      await _pumpLayer(
        tester,
        content: _twoFiniteContent,
        mines: _mines({_minedIndex: 30, _unminedIndex: 30}),
        rigs: rigs,
        impactSequence: 1,
      );
      await tester.pump(const Duration(milliseconds: 240));

      await _pumpLayer(
        tester,
        content: _twoFiniteContent,
        mines: _mines({_minedIndex: 30, _unminedIndex: 30}),
        rigs: [(RigTier.t1, movedCell), (RigTier.t1, otherCell)],
        impactSequence: 1,
      );
      await tester.pump(const Duration(milliseconds: 230));

      expect(find.byKey(_robotKey(_defaultCell)), findsNothing);
      expect(find.byKey(_damageKey(movedCell)), findsNothing);
      expect(find.byKey(_damageKey(otherCell)), findsOneWidget);
      expect(
        _robotArmTransform(tester, movedCell).transform.storage,
        equals(Matrix4.identity().storage),
      );
      expect(
        _robotArmTransform(tester, otherCell).transform.storage,
        isNot(equals(Matrix4.identity().storage)),
      );
    });

    testWidgets('a sub-precision final loss never renders -0.0', (
      tester,
    ) async {
      useControlledFrames();
      await _pumpLayer(
        tester,
        content: _finiteContent,
        mines: _mines({_minedIndex: 0.02}),
      );
      await _pumpLayer(
        tester,
        content: _finiteContent,
        mines: _mines({_minedIndex: 0}),
        impactSequence: 1,
      );
      await tester.pump(const Duration(milliseconds: 470));
      expect(find.byKey(_damageKey(_defaultCell)), findsOneWidget);
      expect(_damageText(tester, _defaultCell), '-<0.1');
    });

    testWidgets('fits a synthetic 100,000 T1 strike inside the 48px box', (
      tester,
    ) async {
      useControlledFrames();
      // Io's authored T1 damage is 100,000/s; use the same magnitude as one
      // observed strike so a large, grouped damage label is exercised without
      // fabricating damage on an unlimited mine.
      final largeContent = MiningContentRegistry.stellarMining(
        maxMineHp: {
          MiningSiteId.landingBasin: {_minedIndex: 1000000},
        },
      );
      await _pumpLayer(
        tester,
        content: largeContent,
        mines: _mines({_minedIndex: 1000000}),
      );
      await _pumpLayer(
        tester,
        content: largeContent,
        mines: _mines({_minedIndex: 900000}),
        impactSequence: 1,
      );
      await tester.pump(const Duration(milliseconds: 470));
      expect(_damageText(tester, _defaultCell), '-100,000');
      final text = find.descendant(
        of: find.byKey(_damageKey(_defaultCell)),
        matching: find.byType(Text),
      );
      expect(tester.widget<Text>(text).maxLines, 1);
      expect(
        find.ancestor(of: text, matching: find.byType(FittedBox)),
        findsOneWidget,
      );
      expect(tester.getRect(text).width, lessThanOrEqualTo(48));
      expect(tester.getRect(find.byKey(_damageKey(_defaultCell))).width, 48);
    });

    testWidgets('a coalesced Lunar strike labels both rigs on one seam', (
      tester,
    ) async {
      useControlledFrames();
      final lunar = _content.site(MiningSiteId.frozenBasin);
      final seam = lunar.deposits.firstWhere((deposit) => deposit.size == 2);
      final seamIndex = lunar.deposits.indexOf(seam);
      final cells = lunar.perimeterCellsByDeposit[seam]!
          .take(2)
          .toList(growable: false);
      expect(cells, hasLength(2));
      final frames = MiningVisuals.depositFramesFor(MiningSiteId.frozenBasin)!;
      final prefix = MiningVisuals.siteKeyPrefix(MiningSiteId.frozenBasin);

      MineSiteView view(double hp) {
        final initial = MiningSave.initial(nowUtc: _start);
        final mines = _openedBandMines(lunar, 2);
        mines[seamIndex] = MineProgress(remainingHp: hp);
        final state = initial.copyWith(
          sites: {
            ...initial.sites,
            MiningSiteId.frozenBasin: initial.sites[MiningSiteId.frozenBasin]!
                .copyWith(
                  stage: MiningSiteStage.built,
                  mines: mines,
                  rigPlacements: [
                    MiningRigPlacement(tier: RigTier.t1, cell: cells[0]),
                    MiningRigPlacement(tier: RigTier.t1, cell: cells[1]),
                  ],
                ),
          },
        );
        return MineSiteView.from(
          state: state,
          content: _content,
          siteId: MiningSiteId.frozenBasin,
          selectedBayId: null,
          isBusy: false,
        );
      }

      Future<void> pump({required double hp, int impactSequence = 0}) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(430, 932);
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });
        await tester.pumpWidget(
          MaterialApp(
            home: AnimatedMiningGridVisualLayer(
              view: view(hp),
              frames: frames,
              impactSequence: impactSequence,
              reducedMotion: false,
              cellSize: 56,
            ),
          ),
        );
        await tester.pump();
      }

      await pump(hp: 2_880_000);
      await pump(hp: 2_879_980, impactSequence: 1);
      await tester.pump(const Duration(milliseconds: 470));
      for (final cell in cells) {
        final finder = find.byKey(Key('$prefix-damage-${cell.x}-${cell.y}'));
        expect(finder, findsOneWidget, reason: 'coalesced strike at $cell');
        expect(
          tester
              .widget<Text>(
                find.descendant(of: finder, matching: find.byType(Text)),
              )
              .data,
          '-10',
        );
      }
    });
  });

  group('real HP strike eligibility', () {
    testWidgets(
      'emits one sound at a visible finite strike, never on load, reduced '
      'motion, or a late miss',
      (tester) async {
        await warmDepositFrames(tester, MiningDepositFrames.gold);
        var impacts = 0;
        await _pumpLayer(
          tester,
          content: _finiteContent,
          mines: _mines({_minedIndex: 40}),
          impactSequence: 8,
          onMiningImpact: () => impacts++,
        );
        await tester.pump(const Duration(seconds: 1));
        expect(impacts, 0);

        await _pumpLayer(
          tester,
          content: _finiteContent,
          mines: _mines({_minedIndex: 30}),
          impactSequence: 9,
          onMiningImpact: () => impacts++,
        );
        await tester.pump(const Duration(milliseconds: 450));
        expect(impacts, 0);
        await tester.pump(const Duration(milliseconds: 20));
        expect(impacts, 1);
        await tester.pump(const Duration(seconds: 1));
        expect(impacts, 1);

        await _pumpLayer(
          tester,
          content: _finiteContent,
          mines: _mines({_minedIndex: 20}),
          impactSequence: 10,
          reducedMotion: true,
          onMiningImpact: () => impacts++,
        );
        await tester.pump(const Duration(seconds: 1));
        expect(impacts, 1);

        await _pumpLayer(
          tester,
          content: _finiteContent,
          mines: _mines({_minedIndex: 10}),
          impactSequence: 11,
          onMiningImpact: () => impacts++,
        );
        // Delayed past the 0.62 contact window: a late frame is a miss.
        await tester.pump(const Duration(milliseconds: 650));
        expect(impacts, 1);
      },
      skip: kIsWeb,
    );

    testWidgets(
      'a background epoch invalidates an active strike without replaying it',
      (tester) async {
        await warmDepositFrames(tester, MiningDepositFrames.gold);
        await _pumpLayer(
          tester,
          content: _finiteContent,
          mines: _mines({_minedIndex: 40}),
          impactSequence: 0,
        );
        await _pumpLayer(
          tester,
          content: _finiteContent,
          mines: _mines({_minedIndex: 30}),
          impactSequence: 1,
        );
        await tester.pump(const Duration(milliseconds: 240));
        expect(_depositAsset(tester), MiningDepositFrames.gold.hit(1));

        await _pumpLayer(
          tester,
          content: _finiteContent,
          mines: _mines({_minedIndex: 30}),
          impactSequence: 1,
          impactEpoch: 1,
        );
        await tester.pump(const Duration(milliseconds: 470));
        expect(find.byKey(_damageKey(_defaultCell)), findsNothing);
        expect(
          {for (var f = 1; f <= 4; f++) MiningDepositFrames.gold.idle(f)},
          contains(_depositAsset(tester)),
          reason: 'the invalidated timeline returns to the resting stage',
        );
      },
      skip: kIsWeb,
    );

    testWidgets(
      'full storage produces no strike, HP decrease does, and selling never '
      'heals or strikes',
      (tester) async {
        await warmDepositFrames(tester, MiningDepositFrames.gold);
        // Landing Basin T1 capacity is 3,600; a full pool grows no cargo.
        await _pumpLayer(
          tester,
          content: _finiteContent,
          mines: _mines({_minedIndex: 40}),
          storedAmount: 3600,
          impactSequence: 0,
        );
        await _pumpLayer(
          tester,
          content: _finiteContent,
          mines: _mines({_minedIndex: 40}),
          storedAmount: 3600,
          impactSequence: 1,
        );
        await tester.pump(const Duration(milliseconds: 470));
        expect(find.byKey(_damageKey(_defaultCell)), findsNothing);
        expect({
          for (var f = 1; f <= 4; f++) MiningDepositFrames.gold.idle(f),
        }, contains(_depositAsset(tester)));

        // A real HP decrease (cargo grew before the storage limit) strikes.
        await _pumpLayer(
          tester,
          content: _finiteContent,
          mines: _mines({_minedIndex: 30}),
          storedAmount: 3590,
          impactSequence: 2,
        );
        await tester.pump(const Duration(milliseconds: 470));
        expect(find.byKey(_damageKey(_defaultCell)), findsOneWidget);
        expect(_damageText(tester, _defaultCell), '-10');

        // Selling empties cargo but leaves HP untouched: no invented strike,
        // and the authored stage still follows the real HP fraction.
        await _pumpLayer(
          tester,
          content: _finiteContent,
          mines: _mines({_minedIndex: 30}),
          impactSequence: 3,
        );
        await tester.pump(const Duration(milliseconds: 470));
        expect(find.byKey(_damageKey(_defaultCell)), findsNothing);
        expect({
          for (var f = 1; f <= 4; f++) MiningDepositFrames.gold.idle(f),
        }, contains(_depositAsset(tester)));
      },
      skip: kIsWeb,
    );

    testWidgets(
      'unlimited art stays healthy and only swings on real cargo growth',
      (tester) async {
        await warmDepositFrames(tester, MiningDepositFrames.gold);
        await _pumpLayer(
          tester,
          content: _unlimitedContent,
          storedAmount: 3000,
          impactSequence: 0,
        );
        await _pumpLayer(
          tester,
          content: _unlimitedContent,
          storedAmount: 3000,
          impactSequence: 1,
        );
        await tester.pump(const Duration(milliseconds: 470));
        expect({
          for (var f = 1; f <= 4; f++) MiningDepositFrames.gold.idle(f),
        }, contains(_depositAsset(tester)));
        expect(find.byKey(_damageKey(_defaultCell)), findsNothing);

        await _pumpLayer(
          tester,
          content: _unlimitedContent,
          storedAmount: 3001,
          impactSequence: 2,
        );
        await tester.pump(const Duration(milliseconds: 240));
        expect(_depositAsset(tester), MiningDepositFrames.gold.hit(1));
        await tester.pump(const Duration(milliseconds: 230));
        expect(find.byKey(_damageKey(_defaultCell)), findsNothing);
      },
      skip: kIsWeb,
    );

    testWidgets(
      'plays the exhaust beat once from positive to zero and never replays a '
      'dry strike',
      (tester) async {
        await warmDepositFrames(tester, MiningDepositFrames.gold);
        await _pumpLayer(
          tester,
          content: _finiteContent,
          mines: _mines({_minedIndex: 10}),
          impactSequence: 0,
        );
        await _pumpLayer(
          tester,
          content: _finiteContent,
          mines: _mines({_minedIndex: 0}),
          impactSequence: 1,
        );
        expect(_depositAsset(tester), MiningDepositFrames.gold.stage(3));
        await tester.pump(const Duration(milliseconds: 240));
        expect(_depositAsset(tester), MiningDepositFrames.gold.exhaust(1));
        await tester.pump(const Duration(milliseconds: 100));
        expect(_depositAsset(tester), MiningDepositFrames.gold.exhaust(2));
        await tester.pump(const Duration(milliseconds: 100));
        expect(_depositAsset(tester), MiningDepositFrames.gold.exhaust(3));
        await tester.pump(const Duration(milliseconds: 30));
        expect(find.byKey(_damageKey(_defaultCell)), findsOneWidget);
        expect(
          _damageText(tester, _defaultCell),
          '-10',
          reason: 'the final strike must report observed loss, never -0',
        );
        await tester.pump(const Duration(milliseconds: 70));
        expect(_depositAsset(tester), MiningDepositFrames.gold.exhaust(4));
        await tester.pump(const Duration(milliseconds: 100));
        expect(_depositAsset(tester), MiningDepositFrames.gold.stage(4));

        // A later sequence while the mine is still dry must not re-play the
        // beat or fabricate a hit.
        await _pumpLayer(
          tester,
          content: _finiteContent,
          mines: _mines({_minedIndex: 0}),
          impactSequence: 2,
        );
        await tester.pump(const Duration(milliseconds: 470));
        expect(_depositAsset(tester), MiningDepositFrames.gold.stage(4));
        expect(find.byKey(_damageKey(_defaultCell)), findsNothing);

        // Re-mounting a depleted view never replays a historical exhaust.
        await tester.pumpWidget(const SizedBox.shrink());
        await _pumpLayer(
          tester,
          content: _finiteContent,
          mines: _mines({_minedIndex: 0}),
          impactSequence: 0,
        );
        await tester.pump(const Duration(milliseconds: 470));
        expect(_depositAsset(tester), MiningDepositFrames.gold.stage(4));
      },
      skip: kIsWeb,
    );

    testWidgets(
      'refills restore the healthy art and resume on a later productive tick '
      'without replaying missed strikes',
      (tester) async {
        await warmDepositFrames(tester, MiningDepositFrames.gold);
        await _pumpLayer(
          tester,
          content: _finiteContent,
          mines: _mines({_minedIndex: 0}),
          impactSequence: 0,
          reducedMotion: true,
        );
        expect(_depositAsset(tester), MiningDepositFrames.gold.stage(4));

        // Refilled to full: effective HP is the authored max, but the
        // refill itself is not production.
        await _pumpLayer(
          tester,
          content: _finiteContent,
          mines: _mines({_minedIndex: 40}),
          storedAmount: 1,
          impactSequence: 1,
          reducedMotion: true,
        );
        await tester.pump(const Duration(milliseconds: 470));
        expect(_depositAsset(tester), MiningDepositFrames.gold.stage(1));
        expect(find.byKey(_damageKey(_defaultCell)), findsNothing);

        await _pumpLayer(
          tester,
          content: _finiteContent,
          mines: _mines({_minedIndex: 30}),
          storedAmount: 2,
          impactSequence: 2,
          reducedMotion: true,
        );
        await tester.pump(const Duration(milliseconds: 470));
        expect(find.byKey(_damageKey(_defaultCell)), findsOneWidget);
      },
      skip: kIsWeb,
    );

    testWidgets(
      'only the draining deposit strikes while a second working mine keeps '
      'swinging',
      (tester) async {
        await warmDepositFrames(tester, MiningDepositFrames.gold);
        final otherCell = _firstAdjacentCell(_unminedDeposit);
        final rigs = [(RigTier.t1, _defaultCell), (RigTier.t1, otherCell)];
        await _pumpLayer(
          tester,
          content: _twoFiniteContent,
          mines: _mines({_minedIndex: 40, _unminedIndex: 80}),
          rigs: rigs,
          impactSequence: 0,
        );
        await _pumpLayer(
          tester,
          content: _twoFiniteContent,
          mines: _mines({_minedIndex: 30, _unminedIndex: 80}),
          rigs: rigs,
          impactSequence: 1,
        );
        await tester.pump(const Duration(milliseconds: 240));
        expect(_depositAsset(tester), MiningDepositFrames.gold.hit(1));
        expect({
          for (var f = 1; f <= 4; f++) MiningDepositFrames.gold.idle(f),
        }, contains(_depositAsset(tester, _unminedDeposit)));
        await tester.pump(const Duration(milliseconds: 230));
        expect(find.byKey(_damageKey(_defaultCell)), findsOneWidget);
        expect(find.byKey(_damageKey(otherCell)), findsNothing);
        final resting = _robotArmTransform(tester, otherCell).transform;
        await tester.pump(const Duration(milliseconds: 60));
        expect(
          _robotArmTransform(tester, otherCell).transform,
          equals(resting),
          reason: 'a non-striking rig must rest through the timeline',
        );
      },
      skip: kIsWeb,
    );

    testWidgets(
      'prunes a recalled rig from an active impact while another keeps '
      'swinging',
      (tester) async {
        await warmDepositFrames(tester, MiningDepositFrames.gold);
        final otherCell = _firstAdjacentCell(_unminedDeposit);
        final rigs = [(RigTier.t1, _defaultCell), (RigTier.t1, otherCell)];
        await _pumpLayer(
          tester,
          content: _twoFiniteContent,
          mines: _mines({_minedIndex: 40, _unminedIndex: 80}),
          rigs: rigs,
          impactSequence: 0,
        );
        await _pumpLayer(
          tester,
          content: _twoFiniteContent,
          mines: _mines({_minedIndex: 30, _unminedIndex: 70}),
          rigs: rigs,
          impactSequence: 1,
        );
        await tester.pump(const Duration(milliseconds: 240));

        // Recall the second rig mid-timeline; the first keeps its snapshot.
        await _pumpLayer(
          tester,
          content: _twoFiniteContent,
          mines: _mines({_minedIndex: 30, _unminedIndex: 70}),
          rigs: [(RigTier.t1, _defaultCell)],
          impactSequence: 1,
        );
        await tester.pump(const Duration(milliseconds: 230));
        expect(find.byKey(_robotKey(otherCell)), findsNothing);
        expect(find.byKey(_damageKey(otherCell)), findsNothing);
        expect(find.byKey(_damageKey(_defaultCell)), findsOneWidget);
      },
      skip: kIsWeb,
    );

    testWidgets(
      'a deferred impact forgets a recalled rig and fires for the one that '
      'stays',
      (tester) async {
        final otherCell = _firstAdjacentCell(_unminedDeposit);
        await _pumpLayer(
          tester,
          content: _twoFiniteContent,
          mines: _mines({_minedIndex: 40, _unminedIndex: 80}),
          rigs: [(RigTier.t1, _defaultCell), (RigTier.t1, otherCell)],
          impactSequence: 0,
        );
        await _pumpLayer(
          tester,
          content: _twoFiniteContent,
          mines: _mines({_minedIndex: 30, _unminedIndex: 70}),
          rigs: [(RigTier.t1, _defaultCell), (RigTier.t1, otherCell)],
          impactSequence: 1,
        );
        // Frames are still cold, so the impact is pending.
        await _pumpLayer(
          tester,
          content: _twoFiniteContent,
          mines: _mines({_minedIndex: 30, _unminedIndex: 70}),
          rigs: [(RigTier.t1, _defaultCell)],
          impactSequence: 1,
        );
        await _drainDecodes(tester);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 470));
        expect(find.byKey(_robotKey(otherCell)), findsNothing);
        expect(find.byKey(_damageKey(otherCell)), findsNothing);
        expect(find.byKey(_damageKey(_defaultCell)), findsOneWidget);
      },
      skip: kIsWeb,
    );
  });

  group('HP-driven art stages', () {
    testWidgets('selects the staged plate from effective HP', (tester) async {
      const cases = <(double, int)>[
        (40, 1),
        (30, 1),
        (29, 2),
        (20, 2),
        (19, 3),
        (10, 3),
        (9, 4),
        (0, 4),
      ];
      for (final (hp, stage) in cases) {
        await _pumpLayer(
          tester,
          content: _finiteContent,
          mines: _mines({_minedIndex: hp}),
          reducedMotion: true,
        );
        expect(
          _depositAsset(tester),
          MiningDepositFrames.gold.stage(stage),
          reason: '$hp HP',
        );
      }
    });

    testWidgets('keeps unlimited art healthy at high cargo', (tester) async {
      for (final stored in [0.0, 1800.0, 3599.0, 3600.0]) {
        await _pumpLayer(tester, storedAmount: stored, reducedMotion: true);
        expect(
          _depositAsset(tester),
          MiningDepositFrames.gold.stage(1),
          reason: '$stored',
        );
      }
    });

    testWidgets(
      'loops idle only for a working mined stage-1 deposit and leaves a dry '
      'neighbour on its stage plate',
      (tester) async {
        final otherCell = _firstAdjacentCell(_unminedDeposit);
        await _pumpLayer(
          tester,
          content: _twoFiniteContent,
          mines: _mines({_minedIndex: 40, _unminedIndex: 0}),
          rigs: [(RigTier.t1, _defaultCell), (RigTier.t1, otherCell)],
        );
        expect(_depositAsset(tester), MiningDepositFrames.gold.idle(1));
        expect(
          _depositAsset(tester, _unminedDeposit),
          MiningDepositFrames.gold.stage(4),
        );
        await tester.pump(const Duration(milliseconds: 125));
        expect(_depositAsset(tester), MiningDepositFrames.gold.idle(2));
        expect(
          _depositAsset(tester, _unminedDeposit),
          MiningDepositFrames.gold.stage(4),
        );
      },
    );

    testWidgets('stops the idle loop outside stage 1', (tester) async {
      await _pumpLayer(
        tester,
        content: _finiteContent,
        mines: _mines({_minedIndex: 29}),
      );
      await tester.pump(const Duration(milliseconds: 500));
      expect(_depositAsset(tester), MiningDepositFrames.gold.stage(2));

      await _pumpLayer(
        tester,
        content: _finiteContent,
        mines: _mines({_minedIndex: 40}),
      );
      expect(_depositAsset(tester), MiningDepositFrames.gold.idle(1));
    });

    testWidgets('loops the four S1 idle frames every 125ms', (tester) async {
      await _pumpLayer(tester);
      expect(_depositAsset(tester), MiningDepositFrames.gold.idle(1));
      await tester.pump(const Duration(milliseconds: 125));
      expect(_depositAsset(tester), MiningDepositFrames.gold.idle(2));
      await tester.pump(const Duration(milliseconds: 125));
      expect(_depositAsset(tester), MiningDepositFrames.gold.idle(3));
      await tester.pump(const Duration(milliseconds: 125));
      expect(_depositAsset(tester), MiningDepositFrames.gold.idle(4));
      await tester.pump(const Duration(milliseconds: 125));
      expect(_depositAsset(tester), MiningDepositFrames.gold.idle(1));
    });
  });

  group('object layer', () {
    testWidgets('renders the staged plate and omits the rig without a rig', (
      tester,
    ) async {
      await _pumpLayer(tester, withRig: false, reducedMotion: true);

      expect(find.byKey(_depositKey(_minedDeposit)), findsOneWidget);
      expect(find.byKey(_robotKey(_defaultCell)), findsNothing);
      expect(_depositAsset(tester), MiningDepositFrames.gold.stage(1));
    });

    testWidgets('animates only the mined deposit and keeps others static', (
      tester,
    ) async {
      await _pumpLayer(tester, reducedMotion: false);
      expect(_depositAsset(tester), MiningDepositFrames.gold.idle(1));
      expect(
        _depositAsset(tester, _unminedDeposit),
        MiningDepositFrames.gold.stage(1),
      );

      await tester.pump(const Duration(milliseconds: 125));
      expect(_depositAsset(tester), MiningDepositFrames.gold.idle(2));
      expect(
        _depositAsset(tester, _unminedDeposit),
        MiningDepositFrames.gold.stage(1),
      );
    });

    testWidgets('renders two rigs targeting one resource without duplication', (
      tester,
    ) async {
      expect(_sharedAdjacentCells, hasLength(2));
      await _pumpLayer(
        tester,
        rigs: [
          (RigTier.t1, _sharedAdjacentCells[0]),
          (RigTier.t2, _sharedAdjacentCells[1]),
        ],
        reducedMotion: true,
      );

      expect(find.byKey(_robotKey(_sharedAdjacentCells[0])), findsOneWidget);
      expect(find.byKey(_robotKey(_sharedAdjacentCells[1])), findsOneWidget);
      expect(find.byKey(_depositKey(_minedDeposit)), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(_depositKey(_minedDeposit)),
          matching: find.byType(Image),
        ),
        findsOneWidget,
      );
      expect(_depositOpacity(tester, _minedDeposit), isNull);
    });

    testWidgets('dims only deposits without a miner', (tester) async {
      await _pumpLayer(tester, reducedMotion: true);

      expect(_depositOpacity(tester), isNull);
      final dimmed = _depositOpacity(tester, _unminedDeposit);
      expect(dimmed, isA<AlwaysStoppedAnimation<double>>());
      expect(dimmed!.value, .62);
    });

    testWidgets('renders the three survey tiers on the deposit art', (
      tester,
    ) async {
      final unsurveyed = _landing.deposits.firstWhere(
        (deposit) => deposit.size > 1,
      );
      await _pumpLayer(tester, reducedMotion: true);

      expect(_depositOpacity(tester, _minedDeposit), isNull);
      final surveyed = _depositOpacity(tester, _unminedDeposit);
      expect(surveyed, isA<AlwaysStoppedAnimation<double>>());
      expect(surveyed!.value, .62);
      final locked = _depositOpacity(tester, unsurveyed);
      expect(locked, isA<AlwaysStoppedAnimation<double>>());
      expect(locked!.value, .35);
    });

    testWidgets('keeps gapless playback on the changing deposit image', (
      tester,
    ) async {
      await _pumpLayer(tester);

      final image = tester.widget<Image>(
        find.descendant(
          of: find.byKey(_depositKey(_minedDeposit)),
          matching: find.byType(Image),
        ),
      );

      expect(image.gaplessPlayback, isTrue);
    });

    testWidgets('disposes both animation controllers when removed', (
      tester,
    ) async {
      await _pumpLayer(tester, reducedMotion: false, impactSequence: 1);
      await tester.pump(const Duration(milliseconds: 100));

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 1));
      expect(tester.takeException(), isNull);
    });

    testWidgets('does not expose obsolete procedural effect keys', (
      tester,
    ) async {
      await _pumpLayer(tester, impactSequence: 1);
      await tester.pump(const Duration(milliseconds: 300));

      for (final effect in [
        'impact',
        'sparks',
        'rock-chips',
        'dust',
        'gold-glow',
      ]) {
        expect(
          find.byKey(
            Key('landing-basin-$effect-${_defaultCell.x}-${_defaultCell.y}'),
          ),
          findsNothing,
        );
      }
    });
  });

  group('robot layout', () {
    testWidgets('selects articulated body and arm layers for every rig tier', (
      tester,
    ) async {
      for (final tier in RigTier.values) {
        await _pumpLayer(tester, rigTier: tier, reducedMotion: true);

        final bodyImage = tester.widget<Image>(
          find.descendant(
            of: find.byKey(_robotBodyKey(_defaultCell)),
            matching: find.byType(Image),
          ),
        );
        final armImage = tester.widget<Image>(
          find.descendant(
            of: find.byKey(_robotArmKey(_defaultCell)),
            matching: find.byType(Image),
          ),
        );

        expect(
          (bodyImage.image as AssetImage).assetName,
          MiningVisuals.miningRobotBodyAsset(tier),
        );
        expect(
          (armImage.image as AssetImage).assetName,
          MiningVisuals.miningRobotArmAsset(tier),
        );
      }
    });

    testWidgets('pins the arm rotation to the authored shoulder pivot', (
      tester,
    ) async {
      await _pumpLayer(tester);

      expect(
        _robotArmTransform(tester, _defaultCell).alignment,
        const Alignment(.33, -.24),
      );
    });

    testWidgets('mirrors the robot only when the deposit sits to its right', (
      tester,
    ) async {
      final cases = <(MiningGridCell, bool)>[
        (
          _perimeterCellWhere(
            (cell, deposit) =>
                deposit.size == 1 &&
                cell.x == deposit.x + deposit.size &&
                cell.y >= deposit.y &&
                cell.y < deposit.y + deposit.size,
          ),
          false,
        ),
        (
          _perimeterCellWhere(
            (cell, deposit) =>
                deposit.size == 1 &&
                cell.x == deposit.x - 1 &&
                cell.y >= deposit.y &&
                cell.y < deposit.y + deposit.size,
          ),
          true,
        ),
        (
          _perimeterCellWhere(
            (cell, deposit) =>
                cell.y == deposit.y - 1 &&
                cell.x + .5 > deposit.x + deposit.size / 2,
          ),
          false,
        ),
        (
          _perimeterCellWhere(
            (cell, deposit) =>
                cell.y == deposit.y + deposit.size &&
                cell.x + .5 < deposit.x + deposit.size / 2,
          ),
          true,
        ),
      ];

      for (final (cell, expectedMirror) in cases) {
        final target = uniqueAdjacentDeposit(
          deposits: _landing.deposits,
          cell: cell,
        )!;
        await _pumpLayer(
          tester,
          cell: cell,
          reducedMotion: true,
          openBands: target.size,
        );
        final flip = _robotFlipTransform(tester, cell).transform.storage[0];
        expect(flip, expectedMirror ? -1 : 1, reason: '$cell');
      }
    });
  });

  group('damage labels', () {
    testWidgets('one valid multi-rig impact renders one label per finite rig', (
      tester,
    ) async {
      final rigs = [
        (RigTier.t1, _sharedAdjacentCells[0]),
        (RigTier.t2, _sharedAdjacentCells[1]),
      ];
      await warmDepositFrames(tester, MiningDepositFrames.gold);
      await _pumpLayer(
        tester,
        content: _finiteContent,
        mines: _mines({_minedIndex: 40}),
        rigs: rigs,
        impactSequence: 0,
      );
      await _pumpLayer(
        tester,
        content: _finiteContent,
        mines: _mines({_minedIndex: 15}),
        rigs: rigs,
        impactSequence: 1,
      );
      await tester.pump(const Duration(milliseconds: 450));
      expect(find.byKey(_damageKey(_sharedAdjacentCells[0])), findsNothing);
      expect(find.byKey(_damageKey(_sharedAdjacentCells[1])), findsNothing);

      await tester.pump(const Duration(milliseconds: 20));
      expect(find.byKey(_damageKey(_sharedAdjacentCells[0])), findsOneWidget);
      expect(find.byKey(_damageKey(_sharedAdjacentCells[1])), findsOneWidget);
      expect(_damageText(tester, _sharedAdjacentCells[0]), '-10');
      expect(_damageText(tester, _sharedAdjacentCells[1]), '-15');
      expect(
        find.descendant(
          of: find.byKey(_damageKey(_sharedAdjacentCells[0])),
          matching: find.byType(ExcludeSemantics),
        ),
        findsOneWidget,
      );
    }, skip: kIsWeb);

    testWidgets('reduced motion fades the value in place', (tester) async {
      await warmDepositFrames(tester, MiningDepositFrames.gold);
      await _pumpLayer(
        tester,
        content: _finiteContent,
        mines: _mines({_minedIndex: 40}),
        impactSequence: 0,
        reducedMotion: true,
      );
      await _pumpLayer(
        tester,
        content: _finiteContent,
        mines: _mines({_minedIndex: 30}),
        impactSequence: 1,
        reducedMotion: true,
      );
      await tester.pump(const Duration(milliseconds: 450));
      expect(find.byKey(_damageKey(_defaultCell)), findsNothing);

      await tester.pump(const Duration(milliseconds: 30));
      expect(find.byKey(_damageKey(_defaultCell)), findsOneWidget);
      expect(_damageText(tester, _defaultCell), '-10');
      final restTopLeft = _damageTopLeft(tester, _defaultCell);
      final firstOpacity = _damageOpacity(tester, _defaultCell);

      await tester.pump(const Duration(milliseconds: 300));
      expect(_damageTopLeft(tester, _defaultCell), restTopLeft);
      expect(_damageOpacity(tester, _defaultCell), lessThan(firstOpacity));
    }, skip: kIsWeb);

    testWidgets('keeps a below-resource label above the rig chip clearance', (
      tester,
    ) async {
      final targetIndex = _landing.deposits.indexOf(
        uniqueAdjacentDeposit(
          deposits: _landing.deposits,
          cell: _belowTargetCell,
        )!,
      );
      final content = MiningContentRegistry.stellarMining(
        maxMineHp: {
          MiningSiteId.landingBasin: {targetIndex: 40},
        },
      );
      await warmDepositFrames(tester, MiningDepositFrames.gold);
      await _pumpLayer(
        tester,
        content: content,
        mines: _mines({targetIndex: 40}),
        cell: _belowTargetCell,
        impactSequence: 0,
        reducedMotion: true,
      );
      await _pumpLayer(
        tester,
        content: content,
        mines: _mines({targetIndex: 30}),
        cell: _belowTargetCell,
        impactSequence: 1,
        reducedMotion: true,
      );
      await tester.pump(const Duration(milliseconds: 470));

      final label = find.byKey(_damageKey(_belowTargetCell));
      expect(label, findsOneWidget);
      final rect = tester.getRect(label);
      expect(
        rect.top,
        greaterThanOrEqualTo(
          _belowTargetCell.y * miningGridCellSize + miningRigChipClearance,
        ),
      );
      expect(
        rect.bottom,
        lessThanOrEqualTo((_belowTargetCell.y + 1) * miningGridCellSize),
      );
    }, skip: kIsWeb);

    testWidgets('drifts a below-resource label downward inside its rig cell', (
      tester,
    ) async {
      final below1x1 = _perimeterCellWhere(
        (cell, deposit) =>
            deposit.size == 1 && deposit.y + deposit.size == cell.y,
      );
      final targetIndex = _landing.deposits.indexOf(
        uniqueAdjacentDeposit(deposits: _landing.deposits, cell: below1x1)!,
      );
      final content = MiningContentRegistry.stellarMining(
        maxMineHp: {
          MiningSiteId.landingBasin: {targetIndex: 40},
        },
      );
      await warmDepositFrames(tester, MiningDepositFrames.gold);
      await _pumpLayer(
        tester,
        content: content,
        mines: _mines({targetIndex: 40}),
        cell: below1x1,
        impactSequence: 0,
      );
      await _pumpLayer(
        tester,
        content: content,
        mines: _mines({targetIndex: 30}),
        cell: below1x1,
        impactSequence: 1,
      );
      await tester.pump(const Duration(milliseconds: 470));

      final earlyRect = tester.getRect(find.byKey(_damageKey(below1x1)));
      final chipBottom =
          below1x1.y * miningGridCellSize + miningRigChipClearance;
      expect(earlyRect.top, greaterThanOrEqualTo(chipBottom));

      await tester.pump(const Duration(milliseconds: 400));
      final lateRect = tester.getRect(find.byKey(_damageKey(below1x1)));
      expect(lateRect.top, greaterThan(earlyRect.top));
      expect(
        lateRect.bottom,
        lessThanOrEqualTo((below1x1.y + 1) * miningGridCellSize),
      );
    }, skip: kIsWeb);

    for (final textScale in const [1.0, 1.3]) {
      testWidgets('sideways labels stay below the rig chip through the tail at '
          'text $textScale', (tester) async {
        final targetOnRight = _sideRigCell(targetOnRight: true);
        final targetOnLeft = _sideRigCell(targetOnRight: false);
        final rigs = [(RigTier.t1, targetOnRight), (RigTier.t1, targetOnLeft)];
        final openBands = [
          for (final (_, cell) in rigs)
            uniqueAdjacentDeposit(
              deposits: _landing.deposits,
              cell: cell,
            )!.size,
        ].reduce((a, b) => a > b ? a : b);
        final indexes = [
          for (final (_, cell) in rigs)
            _landing.deposits.indexOf(
              uniqueAdjacentDeposit(deposits: _landing.deposits, cell: cell)!,
            ),
        ];
        final content = MiningContentRegistry.stellarMining(
          maxMineHp: {
            MiningSiteId.landingBasin: {for (final index in indexes) index: 40},
          },
        );
        await warmDepositFrames(tester, MiningDepositFrames.gold);
        await _pumpLayer(
          tester,
          content: content,
          mines: _mines({for (final index in indexes) index: 40}),
          rigs: rigs,
          impactSequence: 0,
          openBands: openBands,
          textScale: textScale,
        );
        await _pumpLayer(
          tester,
          content: content,
          mines: _mines({for (final index in indexes) index: 30}),
          rigs: rigs,
          impactSequence: 1,
          openBands: openBands,
          textScale: textScale,
        );

        var elapsed = 0;
        for (final step in const [470, 100, 100, 100, 100, 80]) {
          await tester.pump(Duration(milliseconds: step));
          elapsed += step;
          for (final cell in [targetOnRight, targetOnLeft]) {
            final label = find.byKey(_damageKey(cell));
            expect(label, findsOneWidget, reason: 'at ${elapsed}ms $cell');
            final labelRect = tester.getRect(label);
            final chipRect = Rect.fromLTWH(
              cell.x * miningGridCellSize,
              cell.y * miningGridCellSize,
              miningGridCellSize,
              miningRigChipHeight,
            );
            expect(
              labelRect.overlaps(chipRect),
              isFalse,
              reason:
                  'damage label $cell $labelRect drifts into the rig chip '
                  '$chipRect at ${elapsed}ms',
            );
            expect(
              labelRect.top,
              greaterThanOrEqualTo(chipRect.bottom),
              reason:
                  'damage label $cell must sit below the chip at '
                  '${elapsed}ms',
            );
          }
        }
      }, skip: kIsWeb);
    }

    testWidgets('a final strike label stays above the idle badge', (
      tester,
    ) async {
      await warmDepositFrames(tester, MiningDepositFrames.gold);
      await _pumpLayer(
        tester,
        content: _finiteContent,
        mines: _mines({_minedIndex: 10}),
        impactSequence: 0,
      );
      await _pumpLayer(
        tester,
        content: _finiteContent,
        mines: _mines({_minedIndex: 0}),
        impactSequence: 1,
      );

      await tester.pump(const Duration(milliseconds: 470));
      for (var step = 0; step < 5; step++) {
        await tester.pump(const Duration(milliseconds: 80));
      }
      final label = find.byKey(_damageKey(_defaultCell));
      expect(label, findsOneWidget);
      final idleBadgeTop = (_defaultCell.y + 1) * miningGridCellSize - 15;
      expect(
        tester.getRect(label).bottom,
        lessThanOrEqualTo(idleBadgeTop),
        reason: 'the final strike number must not cover the IDLE badge',
      );
    }, skip: kIsWeb);

    testWidgets('damage labels are gone at timeline end', (tester) async {
      await warmDepositFrames(tester, MiningDepositFrames.gold);
      await _pumpLayer(
        tester,
        content: _finiteContent,
        mines: _mines({_minedIndex: 40}),
        impactSequence: 0,
      );
      await _pumpLayer(
        tester,
        content: _finiteContent,
        mines: _mines({_minedIndex: 30}),
        impactSequence: 1,
      );
      await tester.pump(const Duration(milliseconds: 470));
      expect(find.byKey(_damageKey(_defaultCell)), findsOneWidget);

      await tester.pump(const Duration(seconds: 1));
      expect(find.byKey(_damageKey(_defaultCell)), findsNothing);
    }, skip: kIsWeb);

    testWidgets('a cold-cache dropped impact renders no label or strike', (
      tester,
    ) async {
      await _pumpLayer(
        tester,
        content: _finiteContent,
        mines: _mines({_minedIndex: 40}),
        impactSequence: 0,
      );
      await _pumpLayer(
        tester,
        content: _finiteContent,
        mines: _mines({_minedIndex: 30}),
        impactSequence: 1,
      );
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.byKey(_damageKey(_defaultCell)), findsNothing);
      expect({
        for (var f = 1; f <= 4; f++) MiningDepositFrames.gold.idle(f),
      }, contains(_depositAsset(tester)));

      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      });
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 240));
      expect({
        for (var f = 1; f <= 4; f++) MiningDepositFrames.gold.idle(f),
      }, contains(_depositAsset(tester)));
      await tester.pump(const Duration(milliseconds: 230));
      expect(find.byKey(_damageKey(_defaultCell)), findsNothing);
      expect({
        for (var f = 1; f <= 4; f++) MiningDepositFrames.gold.idle(f),
      }, contains(_depositAsset(tester)));
    });
  });

  group('frame loading and reduced motion', () {
    testWidgets(
      'renders empty fallbacks when deposit and robot art cannot load',
      (tester) async {
        await _pumpLayer(
          tester,
          reducedMotion: true,
          assetBundle: _MissingMiningArtBundle(),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(
          find.descendant(
            of: find.byKey(_depositKey(_minedDeposit)),
            matching: find.byType(SizedBox),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byKey(_depositKey(_unminedDeposit)),
            matching: find.byType(SizedBox),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byKey(_robotBodyKey(_defaultCell)),
            matching: find.byType(SizedBox),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byKey(_robotArmKey(_defaultCell)),
            matching: find.byType(SizedBox),
          ),
          findsOneWidget,
        );
      },
      skip: kIsWeb,
    );

    testWidgets('a failed precache retries on a later impact', (tester) async {
      final bundle = _FlakyMiningArtBundle();
      await _pumpLayer(
        tester,
        content: _finiteContent,
        mines: _mines({_minedIndex: 40}),
        impactSequence: 0,
        assetBundle: bundle,
      );
      await tester.pump();

      await _pumpLayer(
        tester,
        content: _finiteContent,
        mines: _mines({_minedIndex: 30}),
        impactSequence: 1,
        assetBundle: bundle,
      );
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.byKey(_damageKey(_defaultCell)), findsNothing);

      bundle.failMining = false;
      await tester.runAsync(() async {
        final context = tester.element(
          find.byType(AnimatedMiningGridVisualLayer),
        );
        for (final path in MiningDepositFrames.gold.all) {
          await precacheImage(AssetImage(path), context);
        }
      });
      await _pumpLayer(
        tester,
        content: _finiteContent,
        mines: _mines({_minedIndex: 20}),
        impactSequence: 2,
        assetBundle: bundle,
      );
      await tester.pump(const Duration(milliseconds: 470));
      expect(find.byKey(_damageKey(_defaultCell)), findsOneWidget);
    }, skip: kIsWeb);

    testWidgets(
      'a decode failure evicts the failed provider so a retry loads valid '
      'bytes',
      (tester) async {
        final bundle = _CorruptMiningArtBundle();
        await _pumpLayer(
          tester,
          content: _finiteContent,
          mines: _mines({_minedIndex: 40}),
          impactSequence: 0,
          assetBundle: bundle,
        );
        await _drainDecodes(tester);

        bundle.corruptMining = false;
        await _pumpLayer(
          tester,
          content: _finiteContent,
          mines: _mines({_minedIndex: 30}),
          impactSequence: 1,
          assetBundle: bundle,
        );
        await _drainDecodes(tester);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 470));
        expect(find.byKey(_damageKey(_defaultCell)), findsOneWidget);
      },
      skip: kIsWeb,
    );

    testWidgets(
      'a recovered frame family remounts deposits out of the error fallback',
      (tester) async {
        final bundle = _CorruptMiningArtBundle();
        await _pumpLayer(
          tester,
          content: _finiteContent,
          mines: _mines({_minedIndex: 40}),
          impactSequence: 0,
          assetBundle: bundle,
        );
        await _drainDecodes(tester);
        await tester.pump();

        Finder rawImageIn(Key depositKey) => find.descendant(
          of: find.byKey(depositKey),
          matching: find.byType(RawImage),
        );
        Finder fallbackIn(Key depositKey) => find.descendant(
          of: find.byKey(depositKey),
          matching: find.byType(SizedBox),
        );
        expect(fallbackIn(_depositKey(_minedDeposit)), findsOneWidget);
        expect(fallbackIn(_depositKey(_unminedDeposit)), findsOneWidget);

        bundle.corruptMining = false;
        await _pumpLayer(
          tester,
          content: _finiteContent,
          mines: _mines({_minedIndex: 30}),
          impactSequence: 1,
          assetBundle: bundle,
        );
        await _drainDecodes(tester);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 470));
        expect(find.byKey(_damageKey(_defaultCell)), findsOneWidget);
        for (final deposit in [_minedDeposit, _unminedDeposit]) {
          final rawImage = rawImageIn(_depositKey(deposit));
          expect(rawImage, findsOneWidget, reason: '$deposit');
          expect(tester.widget<RawImage>(rawImage).image, isNotNull);
          expect(fallbackIn(_depositKey(deposit)), findsNothing);
        }
      },
      skip: kIsWeb,
    );

    testWidgets(
      'reduced motion keeps the static stage and rig transforms fixed',
      (tester) async {
        await _pumpLayer(
          tester,
          content: _finiteContent,
          mines: _mines({_minedIndex: 40}),
          reducedMotion: true,
          impactSequence: 0,
        );
        final restFlip = _robotFlipTransform(tester, _defaultCell).transform;
        final restBody = _robotBodyTransform(tester, _defaultCell).transform;
        final restArm = _robotArmTransform(tester, _defaultCell).transform;

        await _pumpLayer(
          tester,
          content: _finiteContent,
          mines: _mines({_minedIndex: 30}),
          reducedMotion: true,
          impactSequence: 1,
        );
        await tester.pump(const Duration(milliseconds: 500));

        expect(_depositAsset(tester), MiningDepositFrames.gold.stage(1));
        expect(
          _robotFlipTransform(tester, _defaultCell).transform,
          equals(restFlip),
        );
        expect(
          _robotBodyTransform(tester, _defaultCell).transform,
          equals(restBody),
        );
        expect(
          _robotArmTransform(tester, _defaultCell).transform,
          equals(restArm),
        );
      },
    );

    testWidgets('a cold-cache impact is dropped with the resting plate', (
      tester,
    ) async {
      await _pumpLayer(tester);
      await _pumpLayer(tester, storedAmount: 1, impactSequence: 1);
      await tester.pump(const Duration(milliseconds: 200));
      expect({
        for (var f = 1; f <= 4; f++) MiningDepositFrames.gold.idle(f),
      }, contains(_depositAsset(tester)));
      expect(find.byKey(_damageKey(_defaultCell)), findsNothing);
    });
  });

  for (final siteId in animatedMiningSiteIds) {
    group(_content.site(siteId).name, () {
      final site = _content.site(siteId);
      final cell = firstPlayableCell(site);
      final deposit = uniqueAdjacentDeposit(
        deposits: site.deposits,
        cell: cell,
      )!;
      final depositIndex = site.deposits.indexOf(deposit);
      final content = MiningContentRegistry.stellarMining(
        maxMineHp: {
          siteId: {depositIndex: 40},
        },
      );
      final frames = MiningVisuals.depositFramesFor(siteId)!;
      final prefix = MiningVisuals.siteKeyPrefix(siteId);

      String asset(WidgetTester tester) {
        final image = tester.widget<Image>(
          find.descendant(
            of: find.byKey(
              Key('$prefix-deposit-${deposit.x}-${deposit.y}-${deposit.size}'),
            ),
            matching: find.byType(Image),
          ),
        );
        return (image.image as AssetImage).assetName;
      }

      MineSiteView view({required double hp, int impactSequence = 0}) {
        final initial = MiningSave.initial(nowUtc: _start);
        final mines = [...MineProgress.pristineList];
        mines[depositIndex] = MineProgress(
          remainingHp: hp,
          refillAtUtc: hp == 0 ? _start.add(const Duration(hours: 1)) : null,
          everExhausted: hp == 0,
        );
        final state = initial.copyWith(
          sites: {
            ...initial.sites,
            siteId: initial.sites[siteId]!.copyWith(
              stage: MiningSiteStage.built,
              commissioned: true,
              rigPlacements: [MiningRigPlacement(tier: RigTier.t1, cell: cell)],
              mines: mines,
            ),
          },
        );
        return MineSiteView.from(
          state: state,
          content: content,
          siteId: siteId,
          selectedBayId: null,
          isBusy: false,
        );
      }

      Future<void> pump(
        WidgetTester tester, {
        required double hp,
        int impactSequence = 0,
        bool reducedMotion = false,
      }) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(430, 932);
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });
        await tester.pumpWidget(
          MaterialApp(
            home: AnimatedMiningGridVisualLayer(
              view: view(hp: hp, impactSequence: impactSequence),
              frames: frames,
              impactSequence: impactSequence,
              reducedMotion: reducedMotion,
              cellSize: 56,
            ),
          ),
        );
        await tester.pump();
      }

      testWidgets('derives its stage from ${frames.slug} HP', (tester) async {
        for (final entry in {40.0: 1, 29.0: 2, 19.0: 3, 0.0: 4}.entries) {
          await pump(tester, hp: entry.key, reducedMotion: true);
          expect(
            asset(tester),
            frames.stage(entry.value),
            reason: '${entry.key}',
          );
        }
      });

      testWidgets('loops the four ${frames.slug} idle frames at full HP', (
        tester,
      ) async {
        await pump(tester, hp: 40);
        for (var frame = 1; frame <= 4; frame++) {
          expect(asset(tester), frames.idle(frame));
          await tester.pump(const Duration(milliseconds: 125));
        }
        expect(asset(tester), frames.idle(1));
      });

      testWidgets(
        'a warmed finite decrease plays the ${frames.slug} hit and a label',
        (tester) async {
          await warmDepositFrames(tester, frames);
          await pump(tester, hp: 40);
          expect(asset(tester), frames.idle(1));

          await pump(tester, hp: 30, impactSequence: 1);
          await tester.pump(const Duration(milliseconds: 240));
          expect(asset(tester), frames.hit(1));
          await tester.pump(const Duration(milliseconds: 84));
          expect(asset(tester), frames.hit(2));
          await tester.pump(const Duration(milliseconds: 84));
          expect(asset(tester), frames.hit(3));

          await tester.pump(const Duration(milliseconds: 62));
          expect(
            find.byKey(Key('$prefix-damage-${cell.x}-${cell.y}')),
            findsOneWidget,
          );
          await tester.pump(const Duration(seconds: 1));
          expect(
            find.byKey(Key('$prefix-damage-${cell.x}-${cell.y}')),
            findsNothing,
          );
        },
        skip: kIsWeb,
      );

      testWidgets('reduced motion shows the static plate and a still arm', (
        tester,
      ) async {
        Matrix4 arm() => tester
            .widget<Transform>(
              find.byKey(
                Key('$prefix-robot-arm-transform-${cell.x}-${cell.y}'),
              ),
            )
            .transform;
        await pump(tester, hp: 40, reducedMotion: true);
        final rest = arm();
        await pump(tester, hp: 30, reducedMotion: true, impactSequence: 1);
        await tester.pump(const Duration(milliseconds: 500));
        expect(asset(tester), frames.stage(1));
        expect(arm(), equals(rest));
      });
    });
  }
}

/// Every mining image path misses, so each animated-layer [Image.asset]
/// resolves through its errorBuilder instead of decoded art.
class _MissingMiningArtBundle extends CachingAssetBundle {
  @override
  Future<ByteData> load(String key) async {
    if (key.startsWith('assets/images/mining/')) {
      throw FlutterError('Missing $key');
    }
    return rootBundle.load(key);
  }
}

/// Mining image paths miss only while [failMining] holds, so a test can fail
/// a precache attempt and then let a retry resolve the real art.
class _FlakyMiningArtBundle extends CachingAssetBundle {
  bool failMining = true;

  @override
  Future<ByteData> load(String key) async {
    if (failMining && key.startsWith('assets/images/mining/')) {
      throw FlutterError('Missing $key');
    }
    return rootBundle.load(key);
  }
}

/// Mining image paths serve undecodable bytes only while [corruptMining]
/// holds.
class _CorruptMiningArtBundle extends CachingAssetBundle {
  bool corruptMining = true;

  @override
  Future<ByteData> load(String key) async {
    if (corruptMining && key.startsWith('assets/images/mining/')) {
      return ByteData.sublistView(
        Uint8List.fromList(const [0, 1, 2, 3, 4, 5, 6, 7]),
      );
    }
    return rootBundle.load(key);
  }
}
