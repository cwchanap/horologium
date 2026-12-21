import 'dart:math' as math;
import 'dart:ui' as ui show ImageByteFormat, Tristate;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart'
    show DiagnosticsDebugCreator, RenderParagraph, RenderRepaintBoundary;
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:horologium/mining/fleet_dock_view.dart';
import 'package:horologium/mining/mine_site_view.dart';
import 'package:horologium/mining/mining_content.dart';
import 'package:horologium/mining/mining_grid.dart';
import 'package:horologium/mining/mining_state.dart';
import 'package:horologium/mining/presentation/fleet_dock.dart';
import 'package:horologium/mining/presentation/mining_grid_map.dart';
import 'package:horologium/mining/presentation/mining_hex.dart';
import 'package:horologium/mining/presentation/mining_hud.dart';
import 'package:horologium/mining/presentation/mining_merge_reward.dart';
import 'package:horologium/mining/presentation/mining_navigation.dart';
import 'package:horologium/mining/presentation/mining_theme.dart';
import 'package:horologium/mining/presentation/mine_site_screen.dart';
import 'package:horologium/mining/presentation/mining_drag.dart';
import 'package:horologium/mining/presentation/mining_visuals.dart';

import '../../support/mining_grid_fixtures.dart';
import '../../support/mining_visual_frames.dart';
import '../../support/test_fonts.dart';

final _start = DateTime.utc(2026, 8, 26, 12);
final _content = MiningContentRegistry.stellarMining();
final _landingDefinition = _content.site(MiningSiteId.landingBasin);

/// Legal rig cells with pockets and seams open, preserving the authored seam
/// geometry the screen tests exercise.
final _landingRigCells = deployableMiningCells(
  _landingDefinition,
  openBands: 2,
);

/// Two Surveying-0 pockets with finite authored HP: the left and right edge
/// 1x1 deposits that the map must fit HP/countdown chrome inside.
final _leftPocket = _landingDefinition.deposits.firstWhere(
  (deposit) => deposit.size == 1 && deposit.x == 0,
);
final _rightPocket = _landingDefinition.deposits.firstWhere(
  (deposit) => deposit.size == 1 && deposit.x == 11,
);
final _leftPocketIndex = _landingDefinition.deposits.indexOf(_leftPocket);
final _rightPocketIndex = _landingDefinition.deposits.indexOf(_rightPocket);

/// The intermediate column-7 pocket the re-reviewer's 280x480 gutter-cap
/// configuration targets.
final _midPocket = _landingDefinition.deposits.firstWhere(
  (deposit) => deposit.size == 1 && deposit.x == 7,
);
final _midPocketIndex = _landingDefinition.deposits.indexOf(_midPocket);
final _finiteContent = MiningContentRegistry.stellarMining(
  maxMineHp: {
    MiningSiteId.landingBasin: {_leftPocketIndex: 40, _rightPocketIndex: 40},
  },
);

MiningGridCell _cellForDeposit(MiningDepositDefinition deposit) =>
    deployableMiningCells(
      _landingDefinition,
      openBands: deposit.size,
    ).firstWhere(
      (cell) =>
          uniqueAdjacentDeposit(
            deposits: _landingDefinition.deposits,
            cell: cell,
          ) ==
          deposit,
    );

List<MineProgress> _mineStates(
  Map<int, double> remainingHp, {
  DateTime? refillAtUtc,
  Set<int> exhausted = const {},
}) {
  final mines = [...MineProgress.pristineList];
  for (var index = 0; index < mines.length; index++) {
    final remaining = remainingHp[index];
    final everExhausted = remaining == 0 || exhausted.contains(index);
    if (remaining == null && !everExhausted) continue;
    mines[index] = MineProgress(
      remainingHp: remaining,
      refillAtUtc: remaining == 0 ? refillAtUtc : null,
      everExhausted: everExhausted,
    );
  }
  return mines;
}

/// Refilled history opening every band: the minimum legal state for a
/// commissioned site.
final _motherlodeHistory = openMotherlodeHistory(_landingDefinition);

/// [openMotherlodeHistory] with one edge pocket mined down to partial HP
/// (working) or depleted onto its refill deadline (dry) against the authored
/// pocket max (600 on Homeworld). A refilled pocket keeps `everExhausted`
/// so the band derivation still sees two distinct pocket exhaustions — the
/// repository rejects the deeper exhaustion history otherwise. Strictly
/// valid with `commissioned: true` on production content: every band keeps
/// its two exhaustion marks on finite mines, so all four bands stay open
/// and all four rail markers active.
List<MineProgress> _edgePocketMines(int index, {required bool dry}) {
  final mines = openMotherlodeHistory(_landingDefinition);
  mines[index] = dry
      ? MineProgress(
          remainingHp: 0,
          refillAtUtc: _start.add(const Duration(hours: 1)),
          everExhausted: true,
        )
      : MineProgress(
          remainingHp: 300,
          // A refilled pocket keeps its exhaustion mark so the band
          // derivation still sees two distinct pocket exhaustions; the
          // repository rejects the deeper history otherwise.
          everExhausted: mines[index].everExhausted,
        );
  return mines;
}

List<MineProgress> _rightPocketMines({required bool dry}) =>
    _edgePocketMines(_rightPocketIndex, dry: dry);

List<MineProgress> _midPocketMines({required bool dry}) =>
    _edgePocketMines(_midPocketIndex, dry: dry);

/// Refilled history opening pockets and seams only.
final _seamsHistory = _mineStates({}, exhausted: {0, 1});

SiteProgress _progress({
  MiningSiteStage stage = MiningSiteStage.built,
  bool commissioned = false,
  double storedAmount = 0,
  List<MiningRigPlacement> rigs = const [],
  List<MineProgress>? mines,
}) => SiteProgress(
  stage: stage,
  commissioned: commissioned,
  storedAmount: storedAmount,
  rigPlacements: rigs,
  // Commissioning requires an open Motherlode; a fresh uncommissioned site
  // keeps only pockets open.
  mines: mines ?? (commissioned ? _motherlodeHistory : null),
);

MiningSave _stateWith({SiteProgress? landing, int? cash}) {
  final initial = MiningSave.initial(nowUtc: _start);
  return initial.copyWith(
    cash: cash,
    sites: {
      ...initial.sites,
      if (landing != null) MiningSiteId.landingBasin: landing,
    },
  );
}

MiningSave _stateWithTwoSites({
  required double landingCargo,
  required double carbonCargo,
}) {
  final initial = MiningSave.initial(nowUtc: _start);
  return initial.copyWith(
    sites: {
      ...initial.sites,
      MiningSiteId.landingBasin: _progress(
        stage: MiningSiteStage.built,
        storedAmount: landingCargo,
      ),
      MiningSiteId.carbonRidge: _progress(
        stage: MiningSiteStage.built,
        storedAmount: carbonCargo,
      ),
    },
  );
}

MiningSave _stateWithLunarCargo({
  required double landingCargo,
  required double lunarCargo,
}) {
  final initial = MiningSave.initial(nowUtc: _start);
  return initial.copyWith(
    unlockedPlanetIds: const {
      MiningPlanetId.homeworld,
      MiningPlanetId.lunarFrontier,
    },
    sites: {
      ...initial.sites,
      MiningSiteId.landingBasin: _progress(
        stage: MiningSiteStage.built,
        commissioned: true,
        storedAmount: landingCargo,
      ),
      MiningSiteId.frozenBasin: _progress(
        stage: MiningSiteStage.built,
        commissioned: true,
        storedAmount: lunarCargo,
      ),
    },
  );
}

MineSiteView _siteView(
  MiningSave state, {
  DockBayId? selectedBayId,
  bool isBusy = false,
  MiningSiteId siteId = MiningSiteId.landingBasin,
  MiningContentRegistry? content,
  MiningGridCell? movingFrom,
}) => MineSiteView.from(
  state: state,
  content: content ?? _content,
  siteId: siteId,
  selectedBayId: selectedBayId,
  isBusy: isBusy,
  movingFrom: movingFrom,
);

FleetDockView _dockView(
  MiningSave state, {
  DockBayId? selectedBayId,
  bool isBusy = false,
}) => FleetDockView.from(
  state: state,
  content: _content,
  selectedBayId: selectedBayId,
  isBusy: isBusy,
);

Future<void> _pumpMineSite(
  WidgetTester tester, {
  required MineSiteView view,
  required FleetDockView dock,
  Size size = const Size(360, 640),
  EdgeInsets padding = EdgeInsets.zero,
  bool disableAnimations = false,
  bool boldText = false,
  double? letterSpacingOverride,
  double? wordSpacingOverride,
  int impactSequence = 0,
  ValueChanged<MiningGridCell>? onGridCellTap,
  ValueChanged<DockBayId>? onBayTap,
  VoidCallback? onSpawnRig,
  ValueChanged<RigTier>? onBuildRig,
  VoidCallback? onSellCargo,
  VoidCallback? onBack,
  VoidCallback? onSettings,
  ValueChanged<MiningNavigationDestination>? onDestinationSelected,
  double textScale = 1.3,
  bool freshMount = false,
  MiningRigDragSource? dragSource,
  MiningMergeReward? mergeReward,
  MiningRigDragSource? Function(Object session)? resolveDragSource,
  bool Function(MiningRigDragSource source)? onDragStart,
  void Function(MiningRigDragSource source)? onDragEnd,
  void Function(MiningRigDragSource source, MiningGridCell cell)? onGridDrop,
  void Function(MiningRigDragSource source, DockBayId bayId)? onBayDrop,
  void Function(
    MiningGridCell from,
    MiningGridCell to,
    MineSiteMoveAction intent,
  )?
  onRigMove,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
  if (freshMount) {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  }
  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData(brightness: Brightness.dark, fontFamily: 'Orbitron'),
      builder: (context, child) =>
          Material(type: MaterialType.transparency, child: child!),
      home: MediaQuery(
        data: MediaQueryData(
          padding: padding,
          disableAnimations: disableAnimations,
          boldText: boldText,
          letterSpacingOverride: letterSpacingOverride,
          wordSpacingOverride: wordSpacingOverride,
          textScaler: TextScaler.linear(textScale),
        ),
        child: MineSiteScreen(
          view: view,
          fleetDock: dock,
          cash: 100,
          reducedMotion: disableAnimations,
          impactSequence: impactSequence,
          dragSource: dragSource,
          mergeReward: mergeReward,
          resolveDragSource: resolveDragSource,
          onDragStart: onDragStart,
          onDragEnd: onDragEnd,
          onGridDrop: onGridDrop,
          onBayDrop: onBayDrop,
          onRigMove: onRigMove,
          onGridCellTap: onGridCellTap ?? (_) {},
          onBayTap: onBayTap ?? (_) {},
          onSpawnRig: onSpawnRig ?? () {},
          onBuildRig: onBuildRig ?? (_) {},
          onSellCargo: onSellCargo ?? () {},
          onBack: onBack ?? () {},
          onSettings: onSettings ?? () {},
          onDestinationSelected: onDestinationSelected,
        ),
      ),
    ),
  );
  await tester.pump();
}

Future<void> _pumpChromeMap(
  WidgetTester tester, {
  required MineSiteView view,
  Size size = const Size(390, 730),
  EdgeInsets viewportInsets = EdgeInsets.zero,
  double railTop = 0,
  double railBottom = double.infinity,
  double railRight = 8,
  double? railClearRight,
  double? railBelowBottom,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData(brightness: Brightness.dark, fontFamily: 'Orbitron'),
      home: MediaQuery.withClampedTextScaling(
        minScaleFactor: 1,
        maxScaleFactor: 1,
        child: MiningGridMap(
          view: view,
          onCellTap: (_) {},
          impactSequence: 0,
          reducedMotion: true,
          viewportInsets: viewportInsets,
          railTop: railTop,
          railBottom: railBottom,
          railRight: railRight,
          railClearRight: railClearRight,
          railBelowBottom: railBelowBottom,
        ),
      ),
    ),
  );
  await tester.pump();
}

Rect _paddedDepositRect(
  WidgetTester tester,
  MiningDepositDefinition definition,
) {
  final surface = tester.getRect(find.byKey(const Key('mining-grid-surface')));
  final scale = surface.width / miningGridSceneWidth;
  return Rect.fromLTRB(
    surface.left + (definition.x * miningGridCellSize + 2) * scale,
    surface.top + (definition.y * miningGridCellSize + 2) * scale,
    surface.left +
        ((definition.x + definition.size) * miningGridCellSize - 2) * scale,
    surface.top +
        ((definition.y + definition.size) * miningGridCellSize - 2) * scale,
  );
}

List<Rect> _depthDiscRects(WidgetTester tester) => [
  for (final band in MiningBand.values)
    tester.getRect(find.byKey(Key('mining-depth-disc-${band.name}'))),
];

Offset _cellPoint(WidgetTester tester, MiningGridCell cell) {
  final surface = tester.getRect(find.byKey(const Key('mining-grid-surface')));
  final scale = surface.width / miningGridSceneWidth;
  return surface.topLeft +
      Offset(
        (cell.x + .5) * miningGridCellSize * scale,
        (cell.y + .5) * miningGridCellSize * scale,
      );
}

ScrollPosition _scrollPosition(WidgetTester tester) {
  final scrollable = find.descendant(
    of: find.byKey(const Key('mining-grid-map')),
    matching: find.byType(Scrollable),
  );
  return tester.state<ScrollableState>(scrollable.first).position;
}

/// Landscape cavern band: cash chip/cargo top band, gauge column, and the
/// compact navigation toolbar above the left cutout and home indicator.
Rect _unoccludedLandscapeBand(
  Size cavern, {
  double left = 0,
  double bottom = 70,
}) => Rect.fromLTRB(left, 126, cavern.width - 88, cavern.height - bottom);

/// Scene-row coordinate at the viewport centre, measured from rendered
/// geometry so scale and chrome insets cannot drift apart in the test.
double _sceneRowAtViewportCenter(WidgetTester tester) {
  final map = tester.getRect(find.byKey(const Key('mining-grid-map')));
  final surface = tester.getRect(find.byKey(const Key('mining-grid-surface')));
  final rowHeight = surface.height / MiningContentRegistry.mineGridHeight;
  return (map.center.dy - surface.top) / rowHeight;
}

/// Scrolls [cell] into the screen's clear band and returns the first point
/// inside its displayed rect that is clear of the depth rail.
Future<Offset> _scrollToCell(WidgetTester tester, MiningGridCell cell) async {
  final map = tester.getRect(find.byKey(const Key('mining-grid-map')));
  final cargo = find.byKey(const Key('mine-site-cargo'));
  final sell = find.byKey(const Key('mine-site-sell'));
  var clearTop = map.top + 8;
  if (tester.any(cargo)) {
    clearTop = math.max(clearTop, tester.getRect(cargo).bottom + 8);
  }
  final back = find.byKey(const Key('mine-site-back'));
  if (tester.any(back)) {
    clearTop = math.max(clearTop, tester.getRect(back).bottom + 8);
  }
  var clearBottom = map.bottom - 12;
  if (tester.any(sell)) {
    clearBottom = math.min(clearBottom, tester.getRect(sell).top - 2);
  }
  final position = _scrollPosition(tester);
  Rect currentCellRect() {
    final surface = tester.getRect(
      find.byKey(const Key('mining-grid-surface')),
    );
    final scale = surface.width / miningGridSceneWidth;
    final size = miningGridCellSize * scale;
    return Rect.fromLTWH(
      surface.left + cell.x * size,
      surface.top + cell.y * size,
      size,
      size,
    );
  }

  for (var i = 0; i < 8; i++) {
    final rect = currentCellRect();
    if (rect.top < clearTop) {
      position.jumpTo(position.pixels - (clearTop - rect.top));
    } else if (rect.bottom > clearBottom) {
      position.jumpTo(position.pixels + (rect.bottom - clearBottom));
    } else {
      break;
    }
    await tester.pump();
  }

  final surface = tester.getRect(find.byKey(const Key('mining-grid-surface')));
  final scale = surface.width / miningGridSceneWidth;
  final size = miningGridCellSize * scale;
  final cellRect = Rect.fromLTWH(
    surface.left + cell.x * size,
    surface.top + cell.y * size,
    size,
    size,
  );
  final rail = tester.any(find.byKey(const Key('mining-depth-rail')))
      ? tester.getRect(find.byKey(const Key('mining-depth-rail')))
      : Rect.zero;
  return [
    cellRect.center,
    Offset(cellRect.center.dx, cellRect.bottom - 4),
    Offset(cellRect.left + 6, cellRect.center.dy),
    Offset(cellRect.right - 6, cellRect.bottom - 4),
  ].firstWhere(
    (point) =>
        map.contains(point) &&
        !rail.contains(point) &&
        point.dy > clearTop &&
        point.dy <= clearBottom,
    orElse: () => throw TestFailure(
      'no clear tap point for $cell in ${cellRect.toString()}',
    ),
  );
}

/// The UAT save: lodes open and every pocket dry with a T1 rig on its
/// bottom-row cell, so four rigs (left edge to rightmost pocket) idle on
/// row 21, far below the newest band the map used to open on. Four is the
/// site's deployed-rig limit.
MiningSave _idleBottomRowState() => _stateWith(
  landing: _progress(
    storedAmount: 10,
    mines: _mineStates(
      {0: 0, 1: 0, 2: 0, 3: 0, 4: 0, 5: 0},
      refillAtUtc: _start.add(const Duration(hours: 2)),
      exhausted: {6, 7},
    ),
    rigs: [
      for (final pocket in _landingDefinition.deposits.where(
        (deposit) => deposit.size == 1 && (deposit.x <= 2 || deposit.x >= 9),
      ))
        MiningRigPlacement(
          tier: RigTier.t1,
          cell: MiningGridCell(
            pocket.x,
            MiningContentRegistry.mineGridHeight - 1,
          ),
        ),
    ],
  ),
);

/// The Motherlode is open and the player's rigs idle on dry seams and pockets
/// below it, the state a "Reach the Motherlode" goal tap opens on.
MiningSave _idleBelowMotherlodeState() => _stateWith(
  landing: _progress(
    storedAmount: 10,
    mines: _mineStates(
      {0: 0, 6: 0, 7: 0},
      refillAtUtc: _start.add(const Duration(hours: 2)),
      exhausted: {1, 10, 11},
    ),
    rigs: [
      for (final deposit in _landingDefinition.deposits.where(
        (deposit) =>
            deposit == _landingDefinition.deposits[0] ||
            deposit == _landingDefinition.deposits[6] ||
            deposit == _landingDefinition.deposits[7],
      ))
        MiningRigPlacement(tier: RigTier.t1, cell: _cellForDeposit(deposit)),
    ],
  ),
);

/// The Motherlode is open and the only idle rig is on a dry lode, the band
/// right under it.
MiningSave _idleLodeState() => _stateWith(
  landing: _progress(
    storedAmount: 10,
    mines: _mineStates(
      {10: 0},
      refillAtUtc: _start.add(const Duration(hours: 2)),
      exhausted: {0, 1, 6, 7, 11},
    ),
    rigs: [
      MiningRigPlacement(
        tier: RigTier.t1,
        cell: _cellForDeposit(_landingDefinition.deposits[10]),
      ),
    ],
  ),
);

/// Lodes open with one dry mine and an idle T1 rig in each of the lodes, seams
/// and pockets bands (rows 8, 14 and 21), so every idle rig needs its own
/// framing.
MiningSave _idleSpreadState() => _stateWith(
  landing: _progress(
    storedAmount: 10,
    mines: _mineStates(
      {0: 0, 6: 0, 10: 0},
      refillAtUtc: _start.add(const Duration(hours: 2)),
      exhausted: {1, 7},
    ),
    rigs: const [
      MiningRigPlacement(tier: RigTier.t1, cell: MiningGridCell(0, 8)),
      MiningRigPlacement(tier: RigTier.t1, cell: MiningGridCell(0, 14)),
      MiningRigPlacement(tier: RigTier.t1, cell: MiningGridCell(0, 21)),
    ],
  ),
);

/// Lodes open and every seam dry, with an idle T1 rig above the seams and
/// one under each of the first three seams (rows 14 and 17).
MiningSave _idleSeamEdgesState() => _stateWith(
  landing: _progress(
    storedAmount: 10,
    mines: _mineStates(
      {6: 0, 7: 0, 8: 0, 9: 0},
      refillAtUtc: _start.add(const Duration(hours: 2)),
      exhausted: {0, 1},
    ),
    rigs: const [
      MiningRigPlacement(tier: RigTier.t1, cell: MiningGridCell(0, 14)),
      MiningRigPlacement(tier: RigTier.t1, cell: MiningGridCell(1, 17)),
      MiningRigPlacement(tier: RigTier.t1, cell: MiningGridCell(3, 17)),
      MiningRigPlacement(tier: RigTier.t1, cell: MiningGridCell(7, 17)),
    ],
  ),
);

/// The rail-graze arrangement the reviewer restored: the only idle rig sits
/// at (10,17) below the dry rightmost seam. At 430dp column 10 spans
/// x=358.3-394.2, its centre is x=376.25, and the rail begins at x=378 — the
/// cell overlaps the rail's hit rect while keeping its centre column clear.
MiningSave _idleRailGrazeState() => _stateWith(
  landing: _progress(
    storedAmount: 10,
    mines: _mineStates(
      {9: 0},
      refillAtUtc: _start.add(const Duration(hours: 2)),
      exhausted: {0, 1},
    ),
    rigs: const [
      MiningRigPlacement(tier: RigTier.t1, cell: MiningGridCell(10, 17)),
    ],
  ),
);

/// Seams open with the rightmost seam dry and its only rig idle below the
/// seam's right column, in the grid's last column where the depth rail runs.
MiningSave _idleRightEdgeState() => _stateWith(
  landing: _progress(
    storedAmount: 10,
    mines: _mineStates(
      {9: 0},
      refillAtUtc: _start.add(const Duration(hours: 2)),
      exhausted: {0, 1},
    ),
    rigs: const [
      MiningRigPlacement(tier: RigTier.t1, cell: MiningGridCell(11, 17)),
    ],
  ),
);

/// Idle rig cells in the reading order the strip cycles through.
List<MiningGridCell> _idleCellsInOrder(MineSiteView view) => [
  for (final rig in view.rigs)
    if (rig.isIdle) rig.placement.cell,
]..sort((a, b) => a.y != b.y ? a.y.compareTo(b.y) : a.x.compareTo(b.x));

Rect _cellRectOnScreen(WidgetTester tester, MiningGridCell cell) {
  final center = _cellPoint(tester, cell);
  final surface = tester.getRect(find.byKey(const Key('mining-grid-surface')));
  final size = miningGridCellSize * surface.width / miningGridSceneWidth;
  return Rect.fromCenter(center: center, width: size, height: size);
}

/// Whether [cell] is fully visible and clear of every chrome control, the
/// depth rail, and the Sell column, so it can be long-pressed.
void _expectCellClearOfChrome(
  WidgetTester tester,
  MiningGridCell cell, {
  required String reason,
}) {
  final rect = _cellRectOnScreen(tester, cell);
  final map = tester.getRect(find.byKey(const Key('mining-grid-map')));
  expect(
    map.inflate(.01).contains(rect.topLeft) &&
        map.inflate(.01).contains(rect.bottomRight),
    isTrue,
    reason: '$reason $cell $rect leaves the map $map',
  );
  for (final chrome in [
    ..._hudRects(tester),
    _sellControlRect(tester),
    tester.getRect(find.byKey(const Key('mining-depth-rail'))),
  ]) {
    expect(
      rect.overlaps(chrome),
      isFalse,
      reason: '$reason $cell $rect overlaps $chrome',
    );
  }
}

/// Chrome rects that must never cover a reachable grid cell or its rig/HP
/// overlays; keys absent in the current orientation are skipped.
List<Rect> _hudRects(WidgetTester tester) => [
  for (final key in const [
    'mining-cash-chip',
    'mine-site-back',
    'mine-site-cargo',
    'mine-site-sell',
    'fleet-dock',
    'mining-bottom-navigation',
    'mine-site-toolbar',
    'mine-site-right-rail',
  ])
    if (tester.any(find.byKey(Key(key)))) tester.getRect(find.byKey(Key(key))),
];

/// The Sell control's full rect: the mine-site-sell key marks only the hex
/// button, while the tappable column includes the projected-value label
/// below it.
Rect _sellControlRect(WidgetTester tester) => tester.getRect(
  find
      .ancestor(
        of: find.byKey(const Key('mine-site-sell')),
        matching: find.byType(Column),
      )
      .first,
);

/// Every visible slot label must stay inside its authored deposit footprint
/// and clear of any finite HP/countdown chrome — always. Painted marker discs
/// are avoided strictly, with the one Controller-Ruling escape: a graze is
/// tolerated only for a 1x1 pocket behind the compact horizontal rail strip
/// when the exact geometric check proves no inside-footprint label position
/// is disjoint from every painted disc. Rail coverage follows the production
/// corner preference: a label may overlap the invisible 44dp rail hit target
/// only when all four padded corners are hit-rect-blocked. With
/// [allowHitOverlap] false the sweep asserts framed offsets where a
/// hit-clear corner exists, so hit overlaps stay strict there too.
/// The HP/countdown block may overlap a painted marker only for the
/// rail-covered edge 1x1 pockets (rightmost and, under the identical
/// Controller Ruling, leftmost), and only at an intermediate scroll
/// where production's whole fallback search has no marker-clear placement
/// left — [_hpSafePlacementExists] rebuilds that candidate set from the
/// measured rects and the live [MiningGridMap] viewport insets and render
/// bounds, so the overlap fails wherever a safe placement exists, for every
/// other deposit and at every clear framed offset.
void _expectSlotLabelsSafe(
  WidgetTester tester, {
  required MineSiteView view,
  required Size size,
  required MiningContentRegistry content,
  required bool allowHitOverlap,
}) {
  final viewport = Offset.zero & size;
  final mapRect = tester.getRect(find.byType(MiningGridMap));
  final viewportInsets = tester
      .widget<MiningGridMap>(find.byType(MiningGridMap))
      .viewportInsets;
  // Exact-touch paint drift floor for the disc-overlap triggers: layout
  // candidates that touch a disc edge (Rect.overlaps false at equality)
  // render with sub-pixel drift that grows with the scene scale — measured
  // ~0.04px at 30dp cells and 0.2px at 56dp landscape cells — so the floor
  // is scale-aware with a 0.1px minimum.
  final touchNoise = math.max(
    .1,
    .25 *
        tester.getRect(find.byKey(const Key('mining-grid-surface'))).width /
        miningGridSceneWidth,
  );
  final hitTargets = [
    for (final band in MiningBand.values)
      tester.getRect(find.byKey(Key('mining-depth-rail-${band.name}'))),
  ];
  final discs = [
    for (final band in MiningBand.values)
      tester.getRect(find.byKey(Key('mining-depth-disc-${band.name}'))),
  ];
  const epsilon = .51;

  /// The four padded-corner candidate rects production scans, reconstructed
  /// from the measured footprint. Overlaps reproduce production's exact
  /// corner rule — production counts a sub-pixel graze as blocked, so a
  /// tolerance here would reject states production legitimately accepted.
  List<Rect> cornerCandidates(Rect label, Rect chrome) {
    final width = label.width;
    final height = label.height;
    final surface = tester.getRect(
      find.byKey(const Key('mining-grid-surface')),
    );
    final pad = 2 * surface.width / miningGridSceneWidth;
    final inner = chrome.deflate(pad);
    return [
      Rect.fromLTWH(inner.left, inner.top, width, height),
      Rect.fromLTWH(inner.right - width, inner.top, width, height),
      Rect.fromLTWH(inner.left, inner.bottom - height, width, height),
      Rect.fromLTWH(inner.right - width, inner.bottom - height, width, height),
    ];
  }

  bool blockedEverywhere(Rect label, Rect chrome, List<Rect> blockers) =>
      cornerCandidates(
        label,
        chrome,
      ).every((corner) => blockers.any(corner.overlaps));

  for (final deposit in content.site(MiningSiteId.landingBasin).deposits) {
    final suffix = '${deposit.x}-${deposit.y}-${deposit.size}';
    final slotKey = Key('mining-deposit-slots-$suffix');
    if (!tester.any(find.byKey(slotKey))) continue;
    final label = tester.getRect(find.byKey(slotKey));
    if (!label.overlaps(viewport)) continue;
    final chrome = tester.getRect(
      find.byKey(Key('mining-deposit-chrome-$suffix')),
    );
    expect(
      label.left >= chrome.left - epsilon &&
          label.right <= chrome.right + epsilon &&
          label.top >= chrome.top - epsilon &&
          label.bottom <= chrome.bottom + epsilon,
      isTrue,
      reason: 'label $suffix $label must stay inside footprint $chrome',
    );
    if (allowHitOverlap) {
      // Fallback mode: a hit overlap is allowed only where the production
      // corner scan had no hit-clear corner left.
      final hitOverlap = hitTargets.any((t) => label.overlaps(t));
      if (hitOverlap) {
        expect(
          blockedEverywhere(label, chrome, hitTargets),
          isTrue,
          reason:
              'label $suffix $label overlaps a rail hit while a padded '
              'corner stays clear at $size',
        );
      }
    } else {
      for (final target in hitTargets) {
        expect(
          label.overlaps(target),
          isFalse,
          reason: 'label $suffix $label overlaps rail hit $target at $size',
        );
      }
    }
    // Slot labels never overlap a painted marker disc where any
    // inside-footprint label position would be disc-clear. The gate never
    // serves as a general escape hatch for multi-cell deposits or
    // vertical-column rail crossings: an overlap is tolerated only when
    // ALL THREE Controller-Ruling conditions hold simultaneously —
    // (1) the deposit is a 1x1 pocket, (2) the rail is the compact
    // horizontal strip (not the vertical right-edge column), and (3) an
    // exact geometric check proves NO inside-footprint position — the
    // full placement box [footprint.left, footprint.right - label.width]
    // x [footprint.top, footprint.bottom - label.height], zero-margin
    // horizontal AND vertical positions included — is disjoint from all
    // painted discs. Any avoidable overlap on a seam/lode/motherlode, any
    // vertical-rail crossing, or any pocket with even a single disc-clear
    // pixel inside its footprint fails immediately. (The proven
    // unavoidable case is the compact-strip row at 360x640 safe, offsets
    // 457-467: the (0,20) 30px footprint scrolls directly behind the
    // 30px motherlode disc, leaving only a 7px < 7.9px disc-free column
    // and a <= 1px < 4.8px disc-free sliver inside the footprint. At the
    // window's boundary offsets the only disc-free placement spans are
    // the 0.2px slivers [326, 326.2] at 457 and [291, 291.2] at 467 —
    // sub-pixel, inside the ~0.04px paint round-trip noise class — so a
    // placement counts as disc-clear only when its free span holds one
    // full device pixel, the ruling's "single disc-clear pixel" floor.)
    bool discClearPlacementExists(Rect candidate) {
      final width = candidate.width;
      final height = candidate.height;
      if (width > chrome.width || height > chrome.height) return false;
      final boxLeft = chrome.left;
      final boxRight = chrome.right - width;
      final boxTop = chrome.top;
      final boxBottom = chrome.bottom - height;
      if (boxRight < boxLeft || boxBottom < boxTop) return false;
      const pixelRoom = 1.0;

      bool topClearsAt(double x) {
        final blocked = <List<double>>[];
        for (final disc in discs) {
          if (x < disc.right && x + width > disc.left) {
            // Open interval of blocked label tops: the label touches a
            // disc edge without overlapping exactly at the endpoints, so
            // each free span runs closed into the blocked endpoints.
            blocked.add([disc.top - height, disc.bottom]);
          }
        }
        blocked.sort((a, b) => a.first.compareTo(b.first));
        var cursor = boxTop;
        for (final interval in blocked) {
          if (interval.first - cursor >= pixelRoom) return true;
          if (interval.last > cursor) cursor = interval.last;
        }
        return boxBottom - cursor >= pixelRoom;
      }

      // The set of x-overlapping discs is constant between the event
      // columns disc.right and disc.left - width, so scanning the exact
      // 1-D free tops at every event column, box edge and open-region
      // midpoint covers the whole 2-D placement box exactly.
      final columns = <double>{boxLeft, boxRight};
      for (final disc in discs) {
        for (final value in [disc.right, disc.left - width]) {
          if (value > boxLeft && value < boxRight) columns.add(value);
        }
      }
      final sorted = columns.toList()..sort();
      final probes = [...sorted];
      for (var i = 0; i + 1 < sorted.length; i++) {
        probes.add((sorted[i] + sorted[i + 1]) / 2);
      }
      return probes.any(topClearsAt);
    }

    final overlappingDiscs = [
      for (final disc in discs)
        if (label.deflate(touchNoise).overlaps(disc)) disc,
    ];
    if (overlappingDiscs.isNotEmpty) {
      // Vertical right-edge column: one 44dp-wide target column, taller
      // than its four targets. Compact horizontal strip: a full row,
      // wider than tall.
      final railRect = tester.getRect(
        find.byKey(const Key('mining-depth-rail')),
      );
      final compactStrip = railRect.width > railRect.height;
      final unavoidable = !discClearPlacementExists(label);
      expect(
        deposit.size == 1 && compactStrip && unavoidable,
        isTrue,
        reason:
            'label $suffix $label overlaps painted markers '
            '$overlappingDiscs at $size while the Controller-Ruling escape '
            'does not hold (1x1 pocket: ${deposit.size == 1}, compact '
            'strip rail: $compactStrip, no disc-clear inside-footprint '
            'placement: $unavoidable, footprint $chrome) — avoidable '
            'overlap regression',
      );
    }
    final hpKey = Key('mining-deposit-hp-$suffix');
    if (tester.any(find.byKey(hpKey))) {
      final hp = tester.getRect(find.byKey(hpKey));
      expect(
        label.overlaps(hp),
        isFalse,
        reason: 'label $suffix $label overlaps HP chrome $hp at $size',
      );
      for (final disc in discs) {
        // Production treats a candidate touching a disc edge as clear
        // (Rect.overlaps is false at equality), but the painted rect's
        // scene-to-screen round-trip adds sub-pixel drift at exactly
        // those touch placements — the same production-accepted graze
        // class Fix Round 2 measured for the corner scan. Require a real
        // paint overlap deeper than the measured touch drift floor
        // (scale-aware, 0.1px minimum — see [touchNoise]) before gating.
        if (!hp.deflate(touchNoise).overlaps(disc)) continue;
        // Only the rail-covered edge pockets at an intermediate scroll
        // with no marker-clear placement left may overlap: the rightmost
        // pocket per the plan, and the leftmost pocket under the identical
        // Controller Ruling (offset 448 at 360x640 safe insets leaves no
        // bounded placement for its dry block). The rebuilt fallback
        // search rejects any avoidable overlap for both.
        final safePlacement = _hpSafePlacementExists(
          tester,
          view: view,
          mapRect: mapRect,
          viewportInsets: viewportInsets,
          slotRect: label,
          discs: discs,
          deposit: view.deposits.firstWhere(
            (candidate) => candidate.definition == deposit,
          ),
        );
        expect(
          (suffix == '11-20-1' || suffix == '0-20-1') && !safePlacement,
          isTrue,
          reason:
              'HP $suffix $hp overlaps painted marker $disc at $size while '
              'a safe marker-clear placement '
              '${safePlacement ? 'exists' : 'exists for another deposit'}',
        );
      }
    }
  }
}

/// Rebuilds production `_depositChrome`'s HP-block fallback search from
/// measured rects: the preferred full-width block at the edge opposite the
/// slot label, the strips narrowed beside the overlapping marker, the capped
/// one-cell gutter shift, the vertical slide inside the footprint and the
/// free row above/below. Returns whether any candidate is clear of the slot
/// label, the painted markers, the placed rigs and earlier deposits' chrome
/// claims — i.e. whether production had a safe marker-clear placement it
/// failed to use.
bool _hpSafePlacementExists(
  WidgetTester tester, {
  required MineSiteView view,
  required Rect mapRect,
  required EdgeInsets viewportInsets,
  required Rect slotRect,
  required List<Rect> discs,
  required MineSiteDepositView deposit,
}) {
  final surface = tester.getRect(find.byKey(const Key('mining-grid-surface')));
  final scale = surface.width / miningGridSceneWidth;
  final cellScreen = miningGridCellSize * scale;
  final definition = deposit.definition;
  final compact = definition.size == 1;
  // _depositChromePadding is EdgeInsets.all(2) in scene units.
  const pad = 2.0;
  final line = (compact ? 8.0 : 9.0) * 1.1;
  final blockHeight =
      (line + 2 + (compact ? 3 : 4) + (deposit.isExhausted ? line : 0)) * scale;
  final innerLeft = surface.left + definition.x * cellScreen + pad * scale;
  final innerWidthScreen = definition.size * cellScreen - 2 * pad * scale;
  final innerTop = surface.top + definition.y * cellScreen + pad * scale;
  final innerBottom =
      surface.top + (definition.y + definition.size) * cellScreen - pad * scale;

  // Chrome placement is ordered: each deposit reserves its finished block
  // only for later deposits. Rebuild the same prior-claim list from the
  // measured finite-HP and unlimited blocks.
  final depositIndex = view.deposits.indexWhere(
    (candidate) => candidate.definition == definition,
  );
  final priorChromeClaims = <Rect>[];
  for (final prior in view.deposits.take(math.max(0, depositIndex))) {
    final suffix =
        '${prior.definition.x}-${prior.definition.y}-${prior.definition.size}';
    for (final key in [
      Key('mining-deposit-hp-$suffix'),
      Key('mining-deposit-unlimited-$suffix'),
    ]) {
      final finder = find.byKey(key);
      if (tester.any(finder)) priorChromeClaims.add(tester.getRect(finder));
    }
  }

  bool clearsMarkers(Rect rect) => discs.every((disc) => !disc.overlaps(rect));
  bool clearsSlot(Rect rect) => !rect.overlaps(slotRect.inflate(1));
  bool clearsRigs(Rect rect) => view.rigs.every((rig) {
    final cell = rig.placement.cell;
    final rigRect = Rect.fromLTWH(
      surface.left + cell.x * cellScreen,
      surface.top + cell.y * cellScreen,
      cellScreen,
      cellScreen,
    );
    return !rigRect.overlaps(rect);
  });
  bool clears(Rect rect) =>
      clearsSlot(rect) &&
      clearsMarkers(rect) &&
      clearsRigs(rect) &&
      priorChromeClaims.every((claim) => !claim.overlaps(rect));
  // Production's free-row `clearsFixedChrome` runs in map-local screen
  // coordinates against the map's render-box height; these rects are global,
  // so the live render-box bounds shift the same check.
  bool clearsFixedChrome(Rect rect) =>
      (viewportInsets.top <= 0 ||
          rect.top >= mapRect.top + viewportInsets.top) &&
      (viewportInsets.bottom <= 0 ||
          rect.bottom <= mapRect.bottom - viewportInsets.bottom);
  Rect blockAt(double top, {double left = 0, double? width}) => Rect.fromLTWH(
    innerLeft + left,
    top,
    width ?? innerWidthScreen,
    blockHeight,
  );

  // Preferred block: full-width at the edge opposite the slot label.
  final slotAtBottom = innerBottom - slotRect.bottom < slotRect.top - innerTop;
  final currentTop = slotAtBottom ? innerTop : innerBottom - blockHeight;
  if (clears(blockAt(currentTop))) return true;

  // The strips narrowed beside the overlapping markers, else the capped
  // one-cell gutter shift into the authored gutter.
  final current = blockAt(currentTop);
  final overlappingMarkers = discs.where((disc) => disc.overlaps(current));
  if (overlappingMarkers.isNotEmpty) {
    final markerLeft = overlappingMarkers
        .map((disc) => disc.left)
        .reduce(math.min);
    final insideClearScreen = markerLeft - 2 * scale - innerLeft;
    if (insideClearScreen >= 30 * scale) {
      if (clears(blockAt(currentTop, width: insideClearScreen))) return true;
    } else {
      final shiftScreen = math.max(
        markerLeft - 2 * scale - (innerLeft + innerWidthScreen),
        -cellScreen,
      );
      if (innerLeft + shiftScreen >= surface.left &&
          clears(blockAt(currentTop, left: shiftScreen))) {
        return true;
      }
    }
    final markerRight = overlappingMarkers
        .map((disc) => disc.right)
        .reduce(math.max);
    final rightClearScreen =
        innerLeft + innerWidthScreen - markerRight - 2 * scale;
    if (rightClearScreen >= 30 * scale &&
        clears(
          blockAt(
            currentTop,
            left: markerRight + 2 * scale - innerLeft,
            width: rightClearScreen,
          ),
        )) {
      return true;
    }
  }

  // Vertical slide inside the footprint: the inside edges, just above/below
  // the slot label and just above/below every painted marker.
  final minTop = innerTop;
  final maxTop = innerBottom - blockHeight;
  if (maxTop >= minTop) {
    final candidates = <double>{currentTop, minTop, maxTop};
    void add(double value) =>
        candidates.add(value.clamp(minTop, maxTop).toDouble());
    final slotClearance = math.max(2 * scale, 1.0);
    add(slotRect.bottom + slotClearance);
    add(slotRect.top - slotClearance - blockHeight);
    for (final disc in discs) {
      add(disc.bottom + scale);
      add(disc.top - scale - blockHeight);
    }
    if (candidates.any((top) => clears(blockAt(top)))) return true;
  }

  // Free row just above or below the deposit: the block may slide within
  // that row and narrow to the free span beside an obstruction (a rig cell
  // or a neighbouring deposit), inside the padded footprint plus the capped
  // one-cell gutter on either screen side — the same candidate set
  // production's row fallback tries.
  final spanLeft = math.max(surface.left, innerLeft - cellScreen);
  final spanRight = math.min(
    surface.left + miningGridSceneWidth * scale,
    innerLeft + innerWidthScreen + cellScreen,
  );
  ({double left, double top, double width})? clearPlacementInRow(
    int row,
    double rowTop,
    double fallbackTop,
  ) {
    if (row < 0 || row >= view.definition.gridHeight) {
      return null;
    }
    final rowMin = rowTop + pad * scale;
    final rowMax = rowTop + cellScreen - pad * scale - blockHeight;
    if (rowMax < rowMin) return null;
    final obstructions =
        [
              for (final rig in view.rigs)
                if (rig.placement.cell.y == row)
                  Rect.fromLTWH(
                    surface.left + rig.placement.cell.x * cellScreen,
                    rowTop,
                    cellScreen,
                    cellScreen,
                  ),
              for (final other in view.deposits)
                if (other.definition != definition)
                  Rect.fromLTWH(
                    surface.left + other.definition.x * cellScreen,
                    surface.top + other.definition.y * cellScreen,
                    other.definition.size * cellScreen,
                    other.definition.size * cellScreen,
                  ),
            ]
            .where(
              (rect) =>
                  rect.bottom > rowMin &&
                  rect.top < rowTop + cellScreen &&
                  rect.right > spanLeft &&
                  rect.left < spanRight,
            )
            .toList();
    final placements = <({double left, double width})>[
      (left: innerLeft, width: innerWidthScreen),
      // Obstruction-side candidates honour production's scale-aware
      // narrowing floor, so a full-width free span is never rejected.
      for (final rect in obstructions) ...[
        if (spanRight - rect.right >= 30 * scale)
          (
            left: rect.right,
            width: math.min(innerWidthScreen, spanRight - rect.right),
          ),
        if (rect.left - spanLeft >= 30 * scale)
          (
            left: math.max(spanLeft, rect.left - innerWidthScreen),
            width: math.min(innerWidthScreen, rect.left - spanLeft),
          ),
      ],
      // The strip between a span edge and the painted marker row, narrowed
      // to the same scale-aware floor (mirrors production).
      for (final disc in discs) ...[
        if (disc.left - 2 * scale - spanLeft >= 30 * scale)
          (
            left: spanLeft,
            width: math.min(innerWidthScreen, disc.left - 2 * scale - spanLeft),
          ),
        // The placement starts at the marker's right edge, so that edge
        // must lie inside the capped span (mirrors production).
        if (disc.right >= spanLeft && spanRight - disc.right >= 30 * scale)
          (
            left: disc.right,
            width: math.min(innerWidthScreen, spanRight - disc.right),
          ),
      ],
    ];
    final tops = <double>{
      fallbackTop.clamp(rowMin, rowMax).toDouble(),
      rowMin,
      rowMax,
    };
    void add(double value) => tops.add(value.clamp(rowMin, rowMax).toDouble());
    for (final disc in discs) {
      add(disc.bottom + scale);
      add(disc.top - scale - blockHeight);
    }
    for (final placement in placements) {
      if (placement.width <= 0) continue;
      final band = Rect.fromLTWH(
        placement.left,
        rowMin,
        placement.width,
        rowTop + cellScreen - rowMin,
      );
      if (obstructions.any((rect) => rect.overlaps(band))) continue;
      for (final top in tops) {
        final rect = Rect.fromLTWH(
          placement.left,
          top,
          placement.width,
          blockHeight,
        );
        if (clearsFixedChrome(rect) && clears(rect)) {
          return (left: placement.left, top: top, width: placement.width);
        }
      }
    }
    return null;
  }

  final outside = [
    ?clearPlacementInRow(
      definition.y - 1,
      surface.top + (definition.y - 1) * cellScreen,
      innerTop - blockHeight,
    ),
    ?clearPlacementInRow(
      definition.y + definition.size,
      surface.top + (definition.y + definition.size) * cellScreen,
      innerBottom,
    ),
  ];
  return outside.isNotEmpty;
}

/// [extraLegalCells] are rig cells the test state adds on top of the site's
/// legal deploy cells. At maximum scroll no depth-rail target may swallow the
/// centre of a legal target, whatever arrangement the rail takes.
void _expectRailClearOfLegalCellCentres(
  WidgetTester tester,
  Iterable<MiningGridCell> extraLegalCells,
) {
  final surface = tester.getRect(find.byKey(const Key('mining-grid-surface')));
  final cellSize = surface.width / MiningContentRegistry.mineGridWidth;
  final targets = [
    for (final band in MiningBand.values)
      tester.getRect(find.byKey(Key('mining-depth-rail-${band.name}'))),
  ];
  for (final cell in {..._landingRigCells, ...extraLegalCells}) {
    final center =
        surface.topLeft +
        Offset((cell.x + .5) * cellSize, (cell.y + .5) * cellSize);
    for (final target in targets) {
      expect(
        target.contains(center),
        isFalse,
        reason: 'rail target $target covers legal cell $cell centre $center',
      );
    }
  }
}

/// Animated-layer keys proving the top and bottom edge rigs and their mined
/// resources stay on the unobscured cavern: each rig's robot plus the HP
/// chrome of the deposit it mines.
final _edgeCellOverlays = <MiningGridCell, List<String>>{
  const MiningGridCell(4, 1): const [
    'landing-basin-robot-4-1',
    'mining-deposit-chrome-4-2-4',
  ],
  const MiningGridCell(7, 21): const [
    'landing-basin-robot-7-21',
    'mining-deposit-chrome-7-20-1',
  ],
};

/// Scrolls every entry in [overlays] into [band], taps it, and asserts the
/// tap produced exactly one new [cellTaps] callback carrying that cell.
/// Each rig's robot/HP overlays must then sit inside [cavern] and outside
/// every [hud] rect.
Future<void> _expectEdgeCellsTappable(
  WidgetTester tester, {
  required Rect band,
  required Rect cavern,
  required List<Rect> hud,
  required List<MiningGridCell> cellTaps,
  required Map<MiningGridCell, List<String>> overlays,
}) async {
  for (final entry in overlays.entries) {
    final cell = entry.key;
    final point = await _scrollToCell(tester, cell);
    expect(band.contains(point), isTrue, reason: '$cell: $point outside $band');
    for (final chrome in hud) {
      expect(chrome.contains(point), isFalse, reason: '$cell under $chrome');
    }
    cellTaps.clear();
    await tester.tapAt(point);
    await tester.pump();
    expect(
      cellTaps,
      orderedEquals(<MiningGridCell>[cell]),
      reason: 'tap $cell',
    );
    for (final overlayKey in entry.value) {
      final overlay = tester.getRect(find.byKey(Key(overlayKey)));
      expect(
        cavern.contains(overlay.center),
        isTrue,
        reason: '$overlayKey: $overlay',
      );
      for (final chrome in hud) {
        expect(
          chrome.contains(overlay.center),
          isFalse,
          reason: '$overlayKey under $chrome',
        );
      }
    }
  }
}

void main() {
  /// Drains only RenderFlex overflows sourced inside one of [chromeKeys].
  /// Map/band-heading failures are outside those keyed subtrees, so they are
  /// forwarded and still fail the test. Returns a restore callback for
  /// callers that only scope the drain to one pump inside a loop.
  VoidCallback swallowOnlyKeyedChromeOverflows(Set<String> chromeKeys) {
    final previous = FlutterError.onError;
    var active = true;
    void restore() {
      if (!active) return;
      active = false;
      FlutterError.onError = previous;
    }

    addTearDown(restore);
    FlutterError.onError = (details) {
      final exception = details.exception;
      var chromeOverflow =
          exception is FlutterError &&
          exception.message.startsWith('A RenderFlex overflowed by');
      if (chromeOverflow) {
        var underChrome = false;
        for (final node
            in details.informationCollector?.call() ??
                const <DiagnosticsNode>[]) {
          if (node is DiagnosticsDebugCreator && node.value is DebugCreator) {
            (node.value as DebugCreator).element.visitAncestorElements((
              ancestor,
            ) {
              final key = ancestor.widget.key;
              if (key is ValueKey<String> && chromeKeys.contains(key.value)) {
                underChrome = true;
              }
              return !underChrome;
            });
          }
        }
        chromeOverflow = underChrome;
      }
      if (!chromeOverflow) previous?.call(details);
    };
    return restore;
  }

  VoidCallback swallowOnlyFixedChromeOverflows() =>
      swallowOnlyKeyedChromeOverflows(const {
        'mine-site-toolbar',
        'mine-site-right-rail',
        'mine-site-back',
        'mine-site-cargo',
        'mine-site-sell',
        'mine-site-idle-hint',
        'fleet-dock',
        'fleet-dock-spawn',
        'mining-cash-chip',
      });

  VoidCallback swallowOnlyFleetDockOverflows() =>
      swallowOnlyKeyedChromeOverflows(const {'fleet-dock'});

  setUpAll(() async {
    await loadProductionTestFonts();
    // Icons need the generated MaterialIcons asset; the test runner otherwise
    // substitutes the monospace test font and paints solid squares. Chrome
    // skips this load: the spawn-price ink scan is VM-only and the web test
    // fixtures carry no icon font.
    if (kIsWeb) return;
    final icons = FontLoader('MaterialIcons')
      ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
    await icons.load();
  });
  tearDownAll(restoreProductionFontsInWebTests);

  testWidgets(
    'uses the Landing Basin grid layer for an occupied T1 rig',
    (tester) async {
      // Warm the finite gold frames in real async so the layer's
      // _framesReady becomes true via actual precache completion (see
      // landing_basin_grid_visual_layer_test for the rationale).
      await warmDepositFrames(tester, MiningDepositFrames.gold);
      final state = _stateWith(
        landing: _progress(
          mines: _mineStates({6: 2700}, exhausted: {0, 1}),
          rigs: [
            MiningRigPlacement(tier: RigTier.t1, cell: _landingRigCells.first),
          ],
        ),
      );
      await _pumpMineSite(
        tester,
        size: const Size(402, 874),
        view: _siteView(state),
        dock: _dockView(state),
      );

      expect(
        find.byKey(const Key('landing-basin-grid-visual-layer')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('landing-basin-deposit-0-15-2')),
        findsOneWidget,
      );
      expect(find.byKey(const Key('landing-basin-robot-0-14')), findsOneWidget);

      await _pumpMineSite(
        tester,
        size: const Size(402, 874),
        impactSequence: 1,
        view: _siteView(
          _stateWith(
            landing: _progress(
              mines: _mineStates({6: 2600}, exhausted: {0, 1}),
              storedAmount: 10,
              rigs: [
                MiningRigPlacement(
                  tier: RigTier.t1,
                  cell: _landingRigCells.first,
                ),
              ],
            ),
          ),
        ),
        dock: _dockView(state),
      );
      // With the finite frames warmed, _framesReady is true and the one-shot
      // impact fires immediately on the sequence change. Advance into the S1
      // hit window.
      await tester.pump(const Duration(milliseconds: 300));
      expect(
        find.descendant(
          of: find.byKey(const Key('landing-basin-deposit-0-15-2')),
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is Image &&
                widget.image is AssetImage &&
                (widget.image as AssetImage).assetName ==
                    MiningDepositFrames.gold.hit(1),
          ),
        ),
        findsOneWidget,
      );
    },
    // Finite-frame precache needs the VM asset channel; the structural Landing
    // Basin keys are covered on web by the variants test below.
    skip: kIsWeb,
  );

  testWidgets(
    'selects Landing Basin articulated robot tiers per occupied cell',
    (tester) async {
      final state = _stateWith(
        landing: _progress(
          commissioned: true,
          rigs: [
            MiningRigPlacement(tier: RigTier.t4, cell: _landingRigCells[0]),
            MiningRigPlacement(tier: RigTier.t3, cell: _landingRigCells[1]),
          ],
        ),
      );
      await _pumpMineSite(
        tester,
        size: const Size(402, 874),
        view: _siteView(state),
        dock: _dockView(state),
      );

      for (final entry in {
        _landingRigCells[0]: RigTier.t4,
        _landingRigCells[1]: RigTier.t3,
      }.entries) {
        final cell = entry.key;
        final tier = entry.value;
        expect(
          find.byKey(Key('landing-basin-robot-${cell.x}-${cell.y}')),
          findsOneWidget,
        );
        for (final assetPath in [
          MiningVisuals.miningRobotBodyAsset(tier),
          MiningVisuals.miningRobotArmAsset(tier),
        ]) {
          expect(
            find.descendant(
              of: find.byKey(Key('landing-basin-robot-${cell.x}-${cell.y}')),
              matching: find.byWidgetPredicate(
                (widget) =>
                    widget is Image &&
                    widget.image is AssetImage &&
                    (widget.image as AssetImage).assetName == assetPath,
              ),
            ),
            findsOneWidget,
          );
        }
      }
    },
  );

  testWidgets('keeps non-animated sites on the static deposit and rig art', (
    tester,
  ) async {
    final initial = MiningSave.initial(nowUtc: _start);
    final state = initial.copyWith(
      sites: {
        ...initial.sites,
        staticMiningSiteId: _progress(
          stage: MiningSiteStage.built,
          commissioned: true,
          rigs: [
            MiningRigPlacement(
              tier: RigTier.t1,
              cell: firstPlayableCell(_content.site(staticMiningSiteId)),
            ),
          ],
        ),
      },
    );
    final view = _siteView(state, siteId: staticMiningSiteId);
    await _pumpMineSite(
      tester,
      impactSequence: 1,
      view: view,
      dock: _dockView(state),
    );

    for (final id in animatedMiningSiteIds) {
      expect(
        find.byKey(Key('${MiningVisuals.siteKeyPrefix(id)}-grid-visual-layer')),
        findsNothing,
        reason: id.name,
      );
    }
    expect(
      find.byKey(const Key('static-mining-grid-visual-layer')),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(const Key('static-mining-grid-visual-layer')),
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is Image &&
              widget.image is AssetImage &&
              (widget.image as AssetImage).assetName ==
                  view.definition.depositAsset,
        ),
      ),
      findsNWidgets(view.deposits.length),
    );
    expect(
      find.descendant(
        of: find.byKey(const Key('static-mining-grid-visual-layer')),
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is Image &&
              widget.image is AssetImage &&
              (widget.image as AssetImage).assetName ==
                  'assets/images/mining/rigs/t1.png',
        ),
      ),
      findsOneWidget,
    );
  });

  testWidgets('matches the authored 402x874 Mine Site chrome', (tester) async {
    final state = _stateWith(
      cash: 412,
      landing: _progress(
        commissioned: true,
        storedAmount: 30,
        rigs: [
          MiningRigPlacement(tier: RigTier.t1, cell: _landingRigCells.first),
        ],
      ),
    );
    await _pumpMineSite(
      tester,
      size: const Size(402, 874),
      view: _siteView(state),
      dock: _dockView(state),
    );

    expect(
      tester.getRect(find.byKey(const Key('mining-cash-chip'))).topLeft,
      const Offset(0, 54),
    );
    expect(
      tester.getRect(find.byKey(const Key('mine-site-cargo'))),
      const Rect.fromLTWH(306, 50, 84, 84),
    );
    expect(
      tester.getRect(find.byKey(const Key('mine-site-back'))),
      const Rect.fromLTWH(14, 146, 44, 48),
    );
    // The scroll scene scales the 672dp surface to 402dp and starts below
    // the cash chip/cargo gauge band.
    final surface = tester.getRect(
      find.byKey(const Key('mining-grid-surface')),
    );
    expect(surface.left, closeTo(0, .01));
    expect(surface.width, closeTo(402, .01));
    expect(
      tester.getRect(find.byKey(const Key('mining-grid-map'))).topLeft,
      Offset.zero,
    );
    // The 4x4 Motherlode overlay rides the scaled scene.
    final motherlode = tester.getRect(
      find.byKey(const Key('mining-deposit-4-2-4')),
    );
    expect(motherlode.width, closeTo(4 * miningGridCellSize * 402 / 672, .01));
    expect(motherlode.left, closeTo(4 * miningGridCellSize * 402 / 672, .01));
    final sell = _sellControlRect(tester);
    expect(sell.bottom, 874 - 204);
    expect(sell.right, closeTo(382, 4));
  });

  testWidgets(
    'forwards bay, grid cell, sale, back, settings, and nav callbacks',
    (tester) async {
      final state = _stateWith(
        landing: _progress(
          commissioned: true,
          storedAmount: 10,
          rigs: [
            MiningRigPlacement(tier: RigTier.t1, cell: _landingRigCells[1]),
          ],
        ),
      );
      final selected = _siteView(state, selectedBayId: DockBayId.b1);
      final bayTaps = <DockBayId>[];
      final cellTaps = <MiningGridCell>[];
      final destinations = <MiningNavigationDestination>[];
      var sold = false;
      var backed = false;
      var settings = false;

      await _pumpMineSite(
        tester,
        view: selected,
        dock: _dockView(state, selectedBayId: DockBayId.b1),
        onGridCellTap: cellTaps.add,
        onBayTap: bayTaps.add,
        onSellCargo: () => sold = true,
        onBack: () => backed = true,
        onSettings: () => settings = true,
        onDestinationSelected: destinations.add,
      );

      await tester.tap(find.byKey(const ValueKey<String>('b1')));
      await tester.tapAt(await _scrollToCell(tester, _landingRigCells.first));
      await tester.tap(find.byKey(const Key('mine-site-sell')));
      await tester.tap(find.byKey(const Key('mine-site-back')));
      await tester.tap(find.byKey(const Key('mining-nav-settings')));
      await tester.tap(find.byKey(const Key('mining-nav-technology')));

      expect(bayTaps, <DockBayId>[DockBayId.b1]);
      expect(cellTaps, <MiningGridCell>[_landingRigCells.first]);
      expect(sold, isTrue);
      expect(backed, isTrue);
      expect(settings, isTrue);
      expect(destinations, <MiningNavigationDestination>[
        MiningNavigationDestination.technology,
      ]);
    },
  );

  testWidgets('keeps selected bay and grid object semantics accessible', (
    tester,
  ) async {
    final state = _stateWith(
      landing: _progress(
        mines: _seamsHistory,
        rigs: [
          MiningRigPlacement(tier: RigTier.t1, cell: _landingRigCells.first),
        ],
      ),
    );
    await _pumpMineSite(
      tester,
      view: _siteView(state, selectedBayId: DockBayId.b1),
      dock: _dockView(state, selectedBayId: DockBayId.b1),
    );

    expect(find.bySemanticsLabel(RegExp(r'Dock bay B1')), findsOneWidget);
    expect(
      find.bySemanticsLabel(
        RegExp(r'Gold resource 2x2, 1 miners, 1 of 2 slots free'),
      ),
      findsOneWidget,
    );
    expect(
      find.bySemanticsLabel(RegExp(r'T1 rig at \(0,14\)')),
      findsOneWidget,
    );
    final deposit = tester.getRect(
      find.byKey(const Key('mining-deposit-4-2-4')),
    );
    final surface = tester.getRect(
      find.byKey(const Key('mining-grid-surface')),
    );
    final scale = surface.width / miningGridSceneWidth;
    expect(deposit.width, closeTo(4 * miningGridCellSize * scale, .01));
    expect(deposit.height, closeTo(4 * miningGridCellSize * scale, .01));
  });

  testWidgets('anchors the cash chip and cargo gauge over portrait art', (
    tester,
  ) async {
    final state = _stateWith(
      landing: _progress(
        commissioned: true,
        storedAmount: 10,
        rigs: [
          MiningRigPlacement(tier: RigTier.t2, cell: _landingRigCells.first),
        ],
      ),
    );
    await _pumpMineSite(
      tester,
      size: const Size(430, 932),
      view: _siteView(state),
      dock: _dockView(state),
    );

    final cash = tester.getRect(find.byKey(const Key('mining-cash-chip')));
    final gauge = tester.getRect(find.byKey(const Key('mining-cargo-gauge')));
    final cavern = tester.getRect(find.byKey(const Key('mine-site-cavern')));
    expect(cash.width, greaterThanOrEqualTo(64));
    expect(gauge.width, greaterThanOrEqualTo(72));
    expect(gauge.height, greaterThanOrEqualTo(72));
    expect(cavern.overlaps(gauge), isTrue);
    expect(gauge.right, lessThanOrEqualTo(cavern.right));
  });

  testWidgets('uses the cavern as the full-bleed portrait canvas', (
    tester,
  ) async {
    final state = _stateWith();
    await _pumpMineSite(
      tester,
      size: const Size(402, 874),
      view: _siteView(state),
      dock: _dockView(state),
    );

    final cavern = tester.getRect(find.byKey(const Key('mine-site-cavern')));
    expect(cavern, const Rect.fromLTWH(0, 0, 402, 874));
    expect(
      cavern.contains(
        tester.getRect(find.byKey(const Key('fleet-dock'))).center,
      ),
      isTrue,
    );
    expect(
      cavern.contains(
        tester
            .getRect(find.byKey(const Key('mining-bottom-navigation')))
            .center,
      ),
      isTrue,
    );
  });

  testWidgets('shows a large all-unlocked-planet sale with separators', (
    tester,
  ) async {
    final state = _stateWithTwoSites(landingCargo: 0, carbonCargo: 5000);
    await _pumpMineSite(tester, view: _siteView(state), dock: _dockView(state));

    expect(find.text('+15,000'), findsOneWidget);
    expect(
      find.bySemanticsLabel(RegExp(r'Sell all cargo for 15,000 cash')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'binds sale control to all-unlocked cargo while the gauge stays local',
    (tester) async {
      final sell = find.byKey(const Key('mine-site-sell'));

      await _pumpMineSite(
        tester,
        view: _siteView(_stateWithLunarCargo(landingCargo: 10, lunarCargo: 20)),
        dock: _dockView(_stateWithLunarCargo(landingCargo: 10, lunarCargo: 20)),
      );

      expect(
        find.bySemanticsLabel(RegExp(r'Sell all cargo for 160 cash')),
        findsOneWidget,
      );
      expect(find.text('+160'), findsOneWidget);
      expect(tester.widget<OutlinedButton>(sell).onPressed, isNotNull);
      expect(
        tester
            .widget<MiningCargoGauge>(
              find.byKey(const Key('mining-cargo-gauge')),
            )
            .projectedValue,
        40,
        reason: 'the cargo gauge keeps the active-planet projection',
      );

      await _pumpMineSite(
        tester,
        view: _siteView(_stateWithLunarCargo(landingCargo: 0, lunarCargo: 20)),
        dock: _dockView(_stateWithLunarCargo(landingCargo: 0, lunarCargo: 20)),
      );

      expect(
        find.bySemanticsLabel(RegExp(r'Sell all cargo for 120 cash')),
        findsOneWidget,
      );
      expect(find.text('+120'), findsOneWidget);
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

  testWidgets('sells sub-1-cash cargo for a +0 sale', (tester) async {
    // 0.1 Gold at Landing Basin (4 cash/unit) = 0.4 gross, which floors to 0.
    final state = _stateWith(
      landing: _progress(commissioned: true, storedAmount: 0.1),
    );
    await _pumpMineSite(tester, view: _siteView(state), dock: _dockView(state));

    expect(
      find.bySemanticsLabel(RegExp(r'Sell all cargo for 0 cash')),
      findsOneWidget,
    );
    expect(find.text('+0'), findsOneWidget);
    expect(
      tester
          .widget<OutlinedButton>(find.byKey(const Key('mine-site-sell')))
          .onPressed,
      isNotNull,
    );
  });

  testWidgets('busy sale semantics explain the pending action', (tester) async {
    final state = _stateWith(
      landing: _progress(commissioned: true, storedAmount: 10),
    );
    await _pumpMineSite(
      tester,
      view: _siteView(state, isBusy: true),
      dock: _dockView(state),
    );

    expect(find.bySemanticsLabel('Finishing previous action…'), findsOneWidget);
    expect(
      tester
          .widget<OutlinedButton>(find.byKey(const Key('mine-site-sell')))
          .onPressed,
      isNull,
    );
  });

  testWidgets('sell control forwards its semantic tap action to the sale', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    var sold = false;
    final state = _stateWith(
      landing: _progress(commissioned: true, storedAmount: 10),
    );
    await _pumpMineSite(
      tester,
      view: _siteView(state),
      dock: _dockView(state),
      onSellCargo: () => sold = true,
    );

    tester.semantics.performAction(
      find.semantics.byLabel('Sell all cargo for 40 cash.'),
      SemanticsAction.tap,
    );
    expect(sold, isTrue);
    handle.dispose();
  });

  testWidgets('busy sell control keeps its label but drops the tap action', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    final state = _stateWith(
      landing: _progress(commissioned: true, storedAmount: 10),
    );
    await _pumpMineSite(
      tester,
      view: _siteView(state, isBusy: true),
      dock: _dockView(state),
    );

    final node = tester.getSemantics(
      find.byWidgetPredicate(
        (widget) =>
            widget is Semantics &&
            widget.properties.button == true &&
            widget.properties.label == 'Finishing previous action…',
      ),
    );
    expect(
      node.getSemanticsData().hasAction(SemanticsAction.tap),
      isFalse,
      reason: 'a busy sale must not announce an activatable button',
    );
    handle.dispose();
  });

  testWidgets(
    'exposes recall capacity rejection copy without enabling recall',
    (tester) async {
      final state = _stateWith(
        landing: _progress(
          mines: _seamsHistory,
          storedAmount: 6000,
          rigs: [
            MiningRigPlacement(tier: RigTier.t1, cell: _landingRigCells.first),
            MiningRigPlacement(tier: RigTier.t1, cell: _landingRigCells[1]),
          ],
        ),
      );
      await _pumpMineSite(
        tester,
        view: _siteView(state),
        dock: _dockView(state),
      );

      expect(
        find.bySemanticsLabel(
          RegExp(r'T1 rig at \(0,14\).*Sell cargo before recalling this rig'),
        ),
        findsOneWidget,
      );
      expect(
        find.byWidgetPredicate(
          (widget) =>
              widget is Semantics &&
              widget.properties.onTap != null &&
              widget.properties.label != null &&
              widget.properties.label!.contains(
                'Sell cargo before recalling',
              ) &&
              widget.properties.label!.contains('T1 rig at (0,14)'),
        ),
        findsOneWidget,
      );
    },
  );

  testWidgets('keeps the grid viewport inside the cavern at portrait sizes', (
    tester,
  ) async {
    final state = _stateWith(
      landing: _progress(
        commissioned: true,
        rigs: [
          MiningRigPlacement(tier: RigTier.t1, cell: _landingRigCells.first),
        ],
      ),
    );
    await _pumpMineSite(
      tester,
      view: _siteView(state, selectedBayId: DockBayId.b2),
      dock: _dockView(state, selectedBayId: DockBayId.b2),
    );

    for (final size in [
      const Size(360, 640),
      const Size(402, 874),
      const Size(430, 932),
    ]) {
      tester.view.physicalSize = size;
      await tester.pump();
      expect(tester.takeException(), isNull);

      final cavern = tester.getRect(find.byKey(const Key('mine-site-cavern')));
      final map = tester.getRect(find.byKey(const Key('mining-grid-map')));
      expect(cavern.contains(map.topLeft), isTrue);
      expect(cavern.contains(map.bottomRight - const Offset(0.1, 0.1)), isTrue);
      expect(
        tester.getRect(find.byKey(const Key('mining-grid-surface'))).width,
        closeTo(size.width, .01),
      );
      final dock = tester.getRect(find.byKey(const Key('fleet-dock')));
      final nav = tester.getRect(
        find.byKey(const Key('mining-bottom-navigation')),
      );
      expect(dock.overlaps(nav), isFalse);
      expect(nav.bottom, lessThanOrEqualTo(size.height));
    }
  });

  testWidgets(
    'fits landscape cavern and controls inside the fixed right rail',
    (tester) async {
      final state = _stateWith(
        landing: _progress(
          commissioned: true,
          storedAmount: 10,
          rigs: [
            MiningRigPlacement(tier: RigTier.t1, cell: _landingRigCells.first),
          ],
        ),
      );
      await _pumpMineSite(
        tester,
        size: const Size(874, 402),
        view: _siteView(state),
        dock: _dockView(state),
      );

      expect(tester.takeException(), isNull);
      final rail = tester.getRect(
        find.byKey(const Key('mine-site-right-rail')),
      );
      final cavern = tester.getRect(find.byKey(const Key('mine-site-cavern')));
      expect(cavern, const Rect.fromLTWH(0, 0, 770, 402));
      expect(
        tester.getRect(find.byKey(const Key('mine-site-sell'))).left,
        closeTo(271.04, .01),
      );
      expect(rail.width, 104);
      expect(cavern.right, lessThanOrEqualTo(rail.left));
      expect(
        tester.getRect(find.byKey(const Key('mine-site-cargo'))).right,
        lessThanOrEqualTo(rail.left),
      );
      expect(
        tester.getSize(find.byKey(const Key('mine-site-cargo'))).width,
        greaterThanOrEqualTo(72),
      );
      expect(
        tester.getSize(find.byKey(const Key('mine-site-cargo'))).height,
        greaterThanOrEqualTo(72),
      );
      expect(
        rail.contains(
          tester.getRect(find.byKey(const Key('fleet-dock'))).topLeft,
        ),
        isTrue,
      );
      expect(
        tester.getRect(find.byKey(const Key('mining-nav-siteDeck'))).right,
        lessThanOrEqualTo(rail.left),
      );
      expect(
        tester.getRect(find.byKey(const Key('mining-nav-settings'))).right,
        lessThanOrEqualTo(rail.left),
      );
    },
  );

  testWidgets('reduced motion settles grid feedback without overflow', (
    tester,
  ) async {
    final state = _stateWith();
    await _pumpMineSite(
      tester,
      disableAnimations: true,
      view: _siteView(state, selectedBayId: DockBayId.b1),
      dock: _dockView(state, selectedBayId: DockBayId.b1),
    );

    expect(find.byKey(const Key('mining-grid-scroll')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('locked resources stay legible without repeated lock badges', (
    tester,
  ) async {
    // A fresh site exposes only pockets: most of Landing Basin's authored
    // bands are locked. The map must not repeat a floating badge per locked
    // resource; the dimmed resources keep their band requirement in semantics
    // instead.
    final state = _stateWith(landing: _progress());
    await _pumpMineSite(tester, view: _siteView(state), dock: _dockView(state));

    expect(find.text('Surveying 1'), findsNothing);
    expect(find.text('Surveying 2'), findsNothing);
    _scrollPosition(tester).jumpTo(0);
    await tester.pump();
    // Each locked 3x3 lode keeps its own requirement label; the three lodes
    // are separate semantics nodes rather than one merged map node.
    expect(
      find.bySemanticsLabel(
        RegExp(
          r'resource 3x3, 0 miners, \d+ of \d+ slots free\. '
          r'Exhaust 2 pockets to dig deeper · 0/2',
        ),
      ),
      findsNWidgets(3),
    );
    expect(
      find.bySemanticsLabel(
        RegExp(
          r'resource 4x4, 0 miners, \d+ of \d+ slots free\. '
          r'Exhaust 2 pockets to dig deeper · 0/2',
        ),
      ),
      findsOneWidget,
    );
  });

  testWidgets(
    'offsets cash chip, cargo gauge, and nav below safe-area insets',
    (tester) async {
      // _pumpMineSite wraps MineSiteScreen in a zero-padding MediaQuery, which
      // would mask the system insets. Pump the screen directly so the portrait
      // chrome reads MediaQuery.paddingOf(context) from the view padding.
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
        landing: _progress(
          commissioned: true,
          storedAmount: 10,
          rigs: [
            MiningRigPlacement(tier: RigTier.t2, cell: _landingRigCells.first),
          ],
        ),
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(brightness: Brightness.dark, fontFamily: 'Orbitron'),
          builder: (context, child) =>
              Material(type: MaterialType.transparency, child: child!),
          home: MineSiteScreen(
            view: _siteView(state),
            fleetDock: _dockView(state),
            cash: 100,
            onGridCellTap: (_) {},
            onBayTap: (_) {},
            onSpawnRig: () {},
            onBuildRig: (_) {},
            onSellCargo: () {},
            onBack: () {},
            onSettings: () {},
          ),
        ),
      );
      await tester.pump();

      final cash = tester.getRect(find.byKey(const Key('mining-cash-chip')));
      final gauge = tester.getRect(find.byKey(const Key('mine-site-cargo')));
      final nav = tester.getRect(
        find.byKey(const Key('mining-bottom-navigation')),
      );
      expect(cash.top, 54 + 59);
      expect(gauge.top, 50 + 59);
      expect(nav.bottom, 932 - 34);
    },
  );

  testWidgets('keeps the portrait Sell hitbox clear of the dock BUILD pill', (
    tester,
  ) async {
    // 390x780 portrait with a 34px home-indicator inset: the dock header's
    // BUILD pill must not sit under the Sell control. Pump the screen
    // directly so the chrome reads MediaQuery.paddingOf(context) from the
    // view padding.
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 780);
    tester.view.padding = const FakeViewPadding(
      left: 0,
      top: 0,
      right: 0,
      bottom: 34,
    );
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      tester.view.resetPadding();
    });
    final state = _stateWith(
      cash: 100,
      landing: _progress(
        commissioned: true,
        storedAmount: 10,
        rigs: [
          MiningRigPlacement(tier: RigTier.t2, cell: _landingRigCells.first),
        ],
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(brightness: Brightness.dark, fontFamily: 'Orbitron'),
        builder: (context, child) =>
            Material(type: MaterialType.transparency, child: child!),
        home: MineSiteScreen(
          view: _siteView(state),
          fleetDock: _dockView(state),
          cash: 100,
          onGridCellTap: (_) {},
          onBayTap: (_) {},
          onSpawnRig: () {},
          onBuildRig: (_) {},
          onSellCargo: () {},
          onBack: () {},
          onSettings: () {},
        ),
      ),
    );
    await tester.pump();

    expect(find.byKey(const Key('fleet-dock-build')), findsOneWidget);
    final sell = _sellControlRect(tester);
    final build = tester.getRect(find.byKey(const Key('fleet-dock-build')));
    expect(sell.overlaps(build), isFalse, reason: 'sell $sell vs $build');
    expect(sell.bottom, lessThanOrEqualTo(build.top));
  });

  testWidgets(
    'offsets landscape cash chip, toolbar, and right rail by safe-area insets',
    (tester) async {
      // Landscape on a notched device: the cutout side and home-indicator
      // inset must not sit under the cash chip, the compact nav toolbar, or
      // the fleet rail. Pump directly so the landscape chrome reads
      // MediaQuery.paddingOf(context) from the view padding.
      const padLeft = 44.0;
      const padRight = 44.0;
      const padBottom = 21.0;
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(874, 402);
      tester.view.padding = const FakeViewPadding(
        left: padLeft,
        top: 0,
        right: padRight,
        bottom: padBottom,
      );
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        tester.view.resetPadding();
      });
      final state = _stateWith(
        landing: _progress(
          commissioned: true,
          storedAmount: 10,
          rigs: [
            MiningRigPlacement(tier: RigTier.t2, cell: _landingRigCells.first),
          ],
        ),
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(brightness: Brightness.dark, fontFamily: 'Orbitron'),
          builder: (context, child) =>
              Material(type: MaterialType.transparency, child: child!),
          home: MineSiteScreen(
            view: _siteView(state),
            fleetDock: _dockView(state),
            cash: 100,
            onGridCellTap: (_) {},
            onBayTap: (_) {},
            onSpawnRig: () {},
            onBuildRig: (_) {},
            onSellCargo: () {},
            onBack: () {},
            onSettings: () {},
          ),
        ),
      );
      await tester.pump();

      final cash = tester.getRect(find.byKey(const Key('mining-cash-chip')));
      final toolbar = tester.getRect(
        find.byKey(const Key('mine-site-toolbar')),
      );
      final rail = tester.getRect(
        find.byKey(const Key('mine-site-right-rail')),
      );
      final cavern = tester.getRect(find.byKey(const Key('mine-site-cavern')));
      // Cash chip clears the left cutout.
      expect(cash.left, padLeft);
      // Compact nav toolbar clears the left cutout and the home indicator.
      expect(toolbar.left, 12 + padLeft);
      expect(toolbar.bottom, 402 - 16 - padBottom);
      // Right fleet rail clears the right cutout and stays adjacent to the
      // cavern (no overlap, no gap).
      expect(rail.right, 874 - padRight);
      expect(cavern.right, lessThanOrEqualTo(rail.left));
      // Cavern art stays full-bleed on the left edge.
      expect(cavern.left, 0);
      // Cavern art stays full-bleed on the left edge, and the scroll map
      // fills the cavern: the centred scene keeps every cell reachable by
      // vertical scrolling instead of hard-insetting the grid.
      final map = tester.getRect(find.byKey(const Key('mining-grid-map')));
      expect(map.left, 0);
      expect(map.left, lessThanOrEqualTo(cavern.left + 0.1));
      expect(
        tester.getRect(find.byKey(const Key('mining-grid-surface'))).left,
        closeTo((cavern.width - miningGridSceneWidth) / 2, .01),
      );
      // The vertical fleet dock stops above the home-indicator inset: the last
      // bay (b4) must not extend into the bottom 21 px.
      final lastBay = tester.getRect(find.byKey(const ValueKey<String>('b4')));
      expect(lastBay.bottom, lessThanOrEqualTo(402 - padBottom));
    },
  );

  testWidgets(
    'keeps the landscape rail inside safe-area insets on a short phone',
    (tester) async {
      const padLeft = 44.0;
      const padRight = 44.0;
      const padBottom = 21.0;
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(812, 375);
      tester.view.padding = const FakeViewPadding(
        left: padLeft,
        top: 0,
        right: padRight,
        bottom: padBottom,
      );
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        tester.view.resetPadding();
      });
      final built = <RigTier>[];
      final bayTaps = <DockBayId>[];
      final state = _stateWith(
        cash: 200,
        landing: _progress(
          commissioned: true,
          storedAmount: 10,
          rigs: [
            MiningRigPlacement(tier: RigTier.t1, cell: _landingRigCells.first),
          ],
        ),
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(brightness: Brightness.dark, fontFamily: 'Orbitron'),
          builder: (context, child) =>
              Material(type: MaterialType.transparency, child: child!),
          home: MineSiteScreen(
            view: _siteView(state),
            fleetDock: _dockView(state),
            cash: 100,
            onGridCellTap: (_) {},
            onBayTap: bayTaps.add,
            onSpawnRig: () {},
            onBuildRig: built.add,
            onSellCargo: () {},
            onBack: () {},
            onSettings: () {},
          ),
        ),
      );
      await tester.pump();

      expect(tester.takeException(), isNull);
      for (final bay in DockBayId.values) {
        final rect = tester.getRect(find.byKey(ValueKey<String>(bay.name)));
        expect(
          rect.bottom,
          lessThanOrEqualTo(375 - padBottom),
          reason: '${bay.name} bottom $rect',
        );
        expect(
          rect.height,
          greaterThanOrEqualTo(44),
          reason: '${bay.name} height $rect',
        );
      }
      await tester.tap(find.byKey(const ValueKey<String>('b4')));
      await tester.pump();
      expect(bayTaps, <DockBayId>[DockBayId.b4]);

      await tester.ensureVisible(find.byKey(const Key('fleet-dock-build')));
      await tester.pump();
      final pillRect = tester.getRect(
        find.byKey(const Key('fleet-dock-build')),
      );
      expect(pillRect.bottom, lessThanOrEqualTo(375 - padBottom));
      expect(pillRect.height, greaterThanOrEqualTo(44));
      await tester.tap(find.byKey(const Key('fleet-dock-build')));
      await tester.pump();
      expect(built, <RigTier>[RigTier.t4]);
      expect(tester.takeException(), isNull);
    },
  );

  for (final size in const [Size(360, 640), Size(430, 932)]) {
    testWidgets('renders a Ceres site on its cavern and node art at '
        '${size.width.toInt()}x${size.height.toInt()}', (tester) async {
      final initial = MiningSave.initial(nowUtc: _start);
      final state = initial.copyWith(
        technology: const TechnologyLevels(surveying: 5),
        unlockedPlanetIds: MiningPlanetId.values.toSet(),
        activePlanetId: MiningPlanetId.ceresFrontier,
        sites: {
          ...initial.sites,
          MiningSiteId.nickelShoals: _progress(
            stage: MiningSiteStage.built,
            commissioned: true,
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
      final view = _siteView(state, siteId: MiningSiteId.nickelShoals);
      await _pumpMineSite(
        tester,
        size: size,
        view: view,
        dock: _dockView(state),
      );

      expect(tester.takeException(), isNull);
      expect(
        find.byKey(const Key('static-mining-grid-visual-layer')),
        findsOneWidget,
      );
      bool usesAsset(Widget widget, String asset) =>
          widget is Image &&
          widget.image is AssetImage &&
          (widget.image as AssetImage).assetName == asset;
      expect(
        find.byWidgetPredicate(
          (widget) =>
              usesAsset(widget, 'assets/images/mining/caverns/nickel_ore.png'),
        ),
        findsWidgets,
      );
      expect(
        find.byWidgetPredicate(
          (widget) =>
              usesAsset(widget, 'assets/images/mining/nodes/nickel_ore.png'),
        ),
        findsNWidgets(view.deposits.length),
      );
    });
  }

  for (final size in const [Size(360, 640), Size(430, 932)]) {
    testWidgets('renders an Io site on its cavern and node art at '
        '${size.width.toInt()}x${size.height.toInt()}', (tester) async {
      final initial = MiningSave.initial(nowUtc: _start);
      final state = initial.copyWith(
        technology: const TechnologyLevels(surveying: 5),
        unlockedPlanetIds: MiningPlanetId.values.toSet(),
        activePlanetId: MiningPlanetId.ioFrontier,
        sites: {
          ...initial.sites,
          MiningSiteId.sulfurFlats: _progress(
            stage: MiningSiteStage.built,
            commissioned: true,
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
      final view = _siteView(state, siteId: MiningSiteId.sulfurFlats);
      await _pumpMineSite(
        tester,
        size: size,
        view: view,
        dock: _dockView(state),
      );

      expect(tester.takeException(), isNull);
      expect(
        find.byKey(const Key('static-mining-grid-visual-layer')),
        findsOneWidget,
      );
      bool usesAsset(Widget widget, String asset) =>
          widget is Image &&
          widget.image is AssetImage &&
          (widget.image as AssetImage).assetName == asset;
      expect(
        find.byWidgetPredicate(
          (widget) =>
              usesAsset(widget, 'assets/images/mining/caverns/sulfur.png'),
        ),
        findsWidgets,
      );
      expect(
        find.byWidgetPredicate(
          (widget) =>
              usesAsset(widget, 'assets/images/mining/nodes/sulfur.png'),
        ),
        findsNWidgets(view.deposits.length),
      );
    });
  }

  testWidgets('fits frontier spawn costs inside the Spawn hex', (tester) async {
    final semantics = tester.ensureSemantics();
    // Signed distance from p to the pointy-top hex boundary: positive inside.
    double hexInset(Offset p, Size s) {
      final center = Offset(s.width / 2, s.height / 2);
      final vertices = [
        Offset(s.width / 2, 0),
        Offset(s.width, s.height * .25),
        Offset(s.width, s.height * .75),
        Offset(s.width / 2, s.height),
        Offset(0, s.height * .75),
        Offset(0, s.height * .25),
      ];
      var inset = double.infinity;
      double dot(Offset a, Offset b) => a.dx * b.dx + a.dy * b.dy;
      for (var i = 0; i < vertices.length; i++) {
        final a = vertices[i];
        final b = vertices[(i + 1) % vertices.length];
        var normal = Offset(-(b.dy - a.dy), b.dx - a.dx);
        if (dot(center - a, normal) < 0) normal = -normal;
        inset = math.min(inset, dot(p - a, normal) / (b - a).distance);
      }
      return inset;
    }

    spawnChipFinder() => find.descendant(
      of: find.byKey(const Key('fleet-dock-spawn')),
      matching: find.text('T2'),
    );

    // Pumps an unclipped clone of _SpawnHex's compact price row at [rowRect]
    // and counts its glyph subpixels that would land beyond the hex clip.
    // The clone shares the live row's exact icon size, SizedBox gap and text
    // style (read off the rendered tree) so scale and glyph positions cannot
    // drift from the row being checked, and rejects ANY ink outside the hex
    // path — ink beyond it would be removed by the live ClipRect, which the
    // scan must never paper over.
    Future<int> paintedOutsideInkPixels(
      WidgetTester tester, {
      required Rect rowRect,
      required RenderBox hexBox,
      required double textScale,
      required String cost,
      required double iconSize,
      required double gap,
      required TextStyle? textStyle,
    }) async {
      final origin = hexBox.globalToLocal(rowRect.topLeft);
      final hexSize = hexBox.size;
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(brightness: Brightness.dark, fontFamily: 'Orbitron'),
          builder: (context, child) =>
              Material(type: MaterialType.transparency, child: child!),
          home: MediaQuery(
            data: MediaQueryData(textScaler: TextScaler.linear(textScale)),
            child: Stack(
              children: [
                Positioned(
                  left: rowRect.left,
                  top: rowRect.top,
                  child: RepaintBoundary(
                    key: const Key('spawn-price-clone'),
                    child: SizedBox(
                      width: rowRect.width,
                      height: rowRect.height,
                      child: Center(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.add_rounded, size: iconSize),
                              if (gap > 0) SizedBox(width: gap),
                              Text(cost, style: textStyle),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pump();
      Uint8List pixels = Uint8List(0);
      var width = 0;
      var height = 0;
      await tester.runAsync(() async {
        final image = await tester
            .renderObject<RenderRepaintBoundary>(
              find.byKey(const Key('spawn-price-clone')),
            )
            .toImage(pixelRatio: 4);
        try {
          final data = await image.toByteData(
            format: ui.ImageByteFormat.rawStraightRgba,
          );
          width = image.width;
          height = image.height;
          pixels = data!.buffer.asUint8List();
        } finally {
          image.dispose();
        }
      });
      var outside = 0;
      for (var y = 0; y < height; y++) {
        for (var x = 0; x < width; x++) {
          // Any non-zero alpha counts: a faint anti-aliased fringe outside
          // the hex is exactly the clipped ink this scan must reject.
          if (pixels[(y * width + x) * 4 + 3] == 0) continue;
          final inset = hexInset(origin + Offset(x / 4.0, y / 4.0), hexSize);
          // hexInset mirrors miningHexPath's vertices exactly, so inset < 0
          // is ink outside the clip path.
          if (inset < 0) outside++;
        }
      }
      return outside;
    }

    Future<void> checkTier(
      MiningPlanetId planet,
      MiningSiteId site,
      String cost,
      RigTier tier,
      bool chipExpected, {
      bool largeText = false,
    }) async {
      final initial = MiningSave.initial(nowUtc: _start);
      final state = initial.copyWith(
        cash: 90000000,
        unlockedPlanetIds: {MiningPlanetId.homeworld, planet},
        activePlanetId: planet,
        // A T5 on the planet (any bay or site) is the adaptive-T2 trigger.
        docks: {
          ...initial.docks,
          if (tier == RigTier.t2)
            planet: {...initial.docks[planet]!, DockBayId.b4: RigTier.t5},
        },
        sites: {
          ...initial.sites,
          site: _progress(stage: MiningSiteStage.built, commissioned: true),
        },
      );
      final dock = _dockView(state);
      // The large-text probe repeats the review's 2.5x tall-phone case: at
      // that scale, fixed-size chrome elsewhere on the screen overflows by
      // design (its own tests assert that), so swallow only those known
      // overflows and let every hex fit assertion below still see real ones.
      final scales = [1.0, 1.3, if (largeText) 2.5];
      for (final textScale in scales) {
        for (final size in const [
          Size(360, 640),
          Size(390, 844),
          Size(874, 402),
        ]) {
          // 2.5x probes exactly the review's tall-phone case.
          if (textScale == 2.5 && size != const Size(390, 844)) continue;
          final reason =
              '$planet ${tier.name.toUpperCase()} $cost at $size '
              'scale $textScale';
          final restoreOverflowDrain = textScale == 2.5
              ? swallowOnlyFixedChromeOverflows()
              : null;
          try {
            await _pumpMineSite(
              tester,
              size: size,
              view: _siteView(state, siteId: site),
              dock: dock,
              textScale: textScale,
            );
          } finally {
            restoreOverflowDrain?.call();
          }
          final spawnKey = find.byKey(const Key('fleet-dock-spawn'));
          expect(
            find.descendant(of: spawnKey, matching: find.text(cost)),
            findsOneWidget,
            reason: reason,
          );
          // C1 keeps the plain hex; only the adaptive tier gets a chip.
          expect(
            find.descendant(
              of: spawnKey,
              matching: find.text(tier.name.toUpperCase()),
            ),
            chipExpected ? findsOneWidget : findsNothing,
            reason: reason,
          );
          expect(
            find.descendant(
              of: spawnKey,
              matching: find.byWidgetPredicate(
                (widget) =>
                    widget is Image &&
                    widget.image is AssetImage &&
                    (widget.image as AssetImage).assetName ==
                        MiningVisuals.rigAsset(tier),
              ),
            ),
            findsOneWidget,
            reason: reason,
          );
          final hexBox = tester.renderObject<RenderBox>(
            find.ancestor(of: spawnKey, matching: find.byType(MiningHex)),
          );
          expect(
            tester
                .widget<MiningHex>(
                  find.ancestor(of: spawnKey, matching: find.byType(MiningHex)),
                )
                .semanticLabel,
            dock.spawnHint,
            reason: reason,
          );
          // Existing target sizes: 60x44 portrait, 56x56 landscape.
          expect(
            tester.getSize(spawnKey),
            size.width > size.height ? const Size(56, 56) : const Size(60, 44),
            reason: reason,
          );
          final priceRect = tester.getRect(
            find.descendant(of: spawnKey, matching: find.text(cost)),
          );
          final iconRect = tester.getRect(
            find.descendant(
              of: spawnKey,
              matching: find.byIcon(Icons.add_rounded),
            ),
          );
          final path = miningHexPath(hexBox.size);
          if (chipExpected) {
            final chipRect = tester.getRect(spawnChipFinder());
            // The chip must not overlap the compact price or its plus icon.
            expect(chipRect.overlaps(priceRect), isFalse, reason: reason);
            expect(chipRect.overlaps(iconRect), isFalse, reason: reason);
            // Every painted chip corner sits inside the clipped hex, inset
            // past the 1.5 border stroke.
            for (final corner in [
              chipRect.topLeft,
              chipRect.topRight,
              chipRect.bottomLeft,
              chipRect.bottomRight,
            ]) {
              final local = hexBox.globalToLocal(corner);
              expect(
                path.contains(local),
                isTrue,
                reason: '$reason: chip corner $corner leaves the hex',
              );
              expect(
                hexInset(local, hexBox.size),
                greaterThan(.75),
                reason:
                    '$reason: chip corner $corner crosses the border stroke',
              );
            }
          }
          // Rendered semantics: the hex announces exactly the hint plus the
          // price row's compact copy — and no tier chip line, proving the
          // decorative chip is excluded — and stays an enabled tap target.
          final node = tester.getSemantics(
            find.ancestor(
              of: spawnKey,
              matching: find.byWidgetPredicate(
                (widget) =>
                    widget is Semantics &&
                    widget.properties.label == dock.spawnHint,
              ),
            ),
          );
          final data = node.getSemanticsData();
          expect(data.label, '${dock.spawnHint}\n$cost', reason: reason);
          expect(data.flagsCollection.isButton, isTrue, reason: reason);
          // isEnabled true means the enabled-state flag is set and on.
          expect(
            data.flagsCollection.isEnabled,
            ui.Tristate.isTrue,
            reason: reason,
          );
          expect(data.hasAction(SemanticsAction.tap), isTrue, reason: reason);
          expect(tester.takeException(), isNull, reason: reason);
          // Painted fit: the compact price and the plus icon are only
          // proven visible once no glyph subpixel of an unclipped clone of
          // the row would land beyond the hexagonal clip, however FittedBox
          // rescales the row. The glyph scan pumps its own tree, so it runs
          // last — and VM-only, like the file's other font-sensitive
          // checks; Chrome still exercises the layout, chip and semantics
          // assertions above.
          if (!kIsWeb) {
            // The clone must render exactly the live row: read its icon size,
            // the inter-child SizedBox gap and the price text style straight
            // off the rendered tree instead of restating layout constants.
            final liveText = tester.widget<Text>(
              find.descendant(of: spawnKey, matching: find.text(cost)),
            );
            final liveIcon = tester.widget<Icon>(
              find.descendant(
                of: spawnKey,
                matching: find.byIcon(Icons.add_rounded),
              ),
            );
            final liveRow = tester.widget<Row>(
              find.ancestor(
                of: find.descendant(of: spawnKey, matching: find.text(cost)),
                matching: find.byWidgetPredicate(
                  // The price Row is the one whose children hold this exact
                  // Text instance; outer dock rows match find.ancestor too.
                  (widget) =>
                      widget is Row && widget.children.contains(liveText),
                ),
              ),
            );
            final gap = liveRow.children
                .takeWhile((child) => child is! Text)
                .whereType<SizedBox>()
                .fold<double>(0, (width, box) => width + (box.width ?? 0));
            final outside = await paintedOutsideInkPixels(
              tester,
              rowRect: Rect.fromPoints(
                Offset(
                  math.min(priceRect.left, iconRect.left),
                  math.min(priceRect.top, iconRect.top),
                ),
                Offset(
                  math.max(priceRect.right, iconRect.right),
                  math.max(priceRect.bottom, iconRect.bottom),
                ),
              ),
              hexBox: hexBox,
              textScale: textScale,
              cost: cost,
              iconSize: liveIcon.size ?? 12,
              gap: gap,
              textStyle: liveText.style,
            );
            expect(
              outside,
              0,
              reason: '$reason: price/plus ink is clipped by the hex edge',
            );
          }
        }
      }
    }

    for (final (planet, site, cost) in const [
      (MiningPlanetId.lunarFrontier, MiningSiteId.frozenBasin, '40K'),
      (MiningPlanetId.marsFrontier, MiningSiteId.ochreBasin, '1.00M'),
      (MiningPlanetId.ceresFrontier, MiningSiteId.nickelShoals, '3.00M'),
      (MiningPlanetId.ioFrontier, MiningSiteId.sulfurFlats, '4.00M'),
    ]) {
      await checkTier(planet, site, cost, RigTier.t1, false);
    }
    await checkTier(
      MiningPlanetId.homeworld,
      MiningSiteId.landingBasin,
      '50',
      RigTier.t2,
      true,
      largeText: true,
    );
    await checkTier(
      MiningPlanetId.lunarFrontier,
      MiningSiteId.frozenBasin,
      '80K',
      RigTier.t2,
      true,
    );
    await checkTier(
      MiningPlanetId.ioFrontier,
      MiningSiteId.sulfurFlats,
      '8.00M',
      RigTier.t2,
      true,
      largeText: true,
    );
    semantics.dispose();
  });

  testWidgets(
    'adaptive Spawn keeps disabled semantics without a duplicate Build offer',
    (tester) async {
      final semantics = tester.ensureSemantics();
      final initial = MiningSave.initial(nowUtc: _start);
      // A T5 docked on Homeworld makes a default spawn an adaptive T2 at 50.
      MiningSave state({int? cash, bool fullDock = false}) => initial.copyWith(
        cash: cash,
        docks: {
          ...initial.docks,
          MiningPlanetId.homeworld: fullDock
              ? const {
                  DockBayId.b1: RigTier.t1,
                  DockBayId.b2: RigTier.t1,
                  DockBayId.b3: RigTier.t1,
                  DockBayId.b4: RigTier.t5,
                }
              : {
                  ...initial.docks[MiningPlanetId.homeworld]!,
                  DockBayId.b4: RigTier.t5,
                },
        },
        sites: {
          ...initial.sites,
          MiningSiteId.landingBasin: _progress(
            stage: MiningSiteStage.built,
            commissioned: true,
          ),
        },
      );

      // The rendered label is the exact reason plus the price row's compact
      // copy (the price paragraph merges in; the decorative chip must not).
      Future<void> checkDisabled(
        MiningSave save,
        bool busy,
        String reason,
      ) async {
        final hint = '$reason\n50';
        await _pumpMineSite(
          tester,
          view: _siteView(save, isBusy: busy),
          dock: _dockView(save, isBusy: busy),
        );
        final node = tester.getSemantics(
          find.ancestor(
            of: find.byKey(const Key('fleet-dock-spawn')),
            matching: find.byWidgetPredicate(
              (widget) =>
                  widget is Semantics && widget.properties.label == reason,
            ),
          ),
        );
        final data = node.getSemanticsData();
        expect(data.label, hint);
        // isEnabled false means the enabled-state flag is set but off: the
        // hex reports as a real, disabled control, not a plain label.
        expect(data.flagsCollection.isEnabled, ui.Tristate.isFalse);
        expect(data.flagsCollection.isButton, isFalse);
        expect(data.hasAction(SemanticsAction.tap), isFalse);
        // Build never repeats the spawn's adaptive tier.
        expect(find.textContaining('BUILD T2'), findsNothing);
      }

      await checkDisabled(state(cash: 25), false, 'Need 50 cash.');
      expect(find.byKey(const Key('fleet-dock-build')), findsNothing);
      await checkDisabled(
        state(cash: 1000, fullDock: true),
        false,
        'Dock is full.',
      );
      expect(find.byKey(const Key('fleet-dock-build')), findsNothing);
      await checkDisabled(
        state(cash: 1000),
        true,
        'Finishing previous action…',
      );
      // Busy keeps the next-tier Build pill, not another T2 offer.
      expect(find.text('BUILD T5 · 400'), findsOneWidget);
      semantics.dispose();
    },
  );

  testWidgets('reads Lunar pocket HP and buy costs whole, never clipped', (
    tester,
  ) async {
    final initial = MiningSave.initial(nowUtc: _start);
    final state = initial.copyWith(
      cash: 2000000,
      unlockedPlanetIds: {
        MiningPlanetId.homeworld,
        MiningPlanetId.lunarFrontier,
      },
      activePlanetId: MiningPlanetId.lunarFrontier,
      sites: {
        ...initial.sites,
        MiningSiteId.frozenBasin: _progress(
          stage: MiningSiteStage.built,
          commissioned: true,
        ),
      },
    );
    // Rect widths are measured through every ancestor transform, so a
    // FittedBox shrink shows up as a ratio below one.
    double shrink(WidgetTester tester, Finder text) =>
        tester.getRect(text).width / tester.getSize(text).width;

    for (final size in const [Size(360, 640), Size(390, 844), Size(874, 402)]) {
      await _pumpMineSite(
        tester,
        size: size,
        view: _siteView(state, siteId: MiningSiteId.frozenBasin),
        dock: _dockView(state, selectedBayId: DockBayId.b1),
      );
      final reason = '$size';

      final hp = find.textContaining('480K/480K');
      expect(hp, findsWidgets, reason: reason);
      for (final label in hp.evaluate().map((e) => find.byWidget(e.widget))) {
        final chrome = tester.getRect(
          find.ancestor(
            of: label,
            matching: find.byWidgetPredicate(
              (w) => w.key.toString().contains('mining-deposit-hp-'),
            ),
          ),
        );
        final rect = tester.getRect(label);
        expect(
          rect.left,
          greaterThanOrEqualTo(chrome.left - .5),
          reason: reason,
        );
        expect(
          rect.right,
          lessThanOrEqualTo(chrome.right + .5),
          reason: reason,
        );
        // The pocket cell is ~30dp wide at 360dp with 12 columns. The whole
        // `480,000/480,000` form would shrink below half; `480K/480K` keeps
        // most of its type size.
        if (!kIsWeb) {
          expect(shrink(tester, label), greaterThan(.4), reason: reason);
        }
      }

      final build = find.descendant(
        of: find.byKey(const Key('fleet-dock-build')),
        matching: find.textContaining('BUILD T'),
      );
      expect(build, findsOneWidget, reason: reason);
      expect(tester.widget<Text>(build).data, endsWith('K'), reason: reason);
      expect(
        tester.getRect(build).right,
        lessThanOrEqualTo(
          tester.getRect(find.byKey(const Key('fleet-dock-build'))).right + .5,
        ),
        reason: reason,
      );

      final spawn = find.descendant(
        of: find.byKey(const Key('fleet-dock-spawn')),
        matching: find.text('40K'),
      );
      expect(spawn, findsOneWidget, reason: reason);
      final hex = tester.getRect(find.byKey(const Key('fleet-dock-spawn')));
      final cost = tester.getRect(spawn);
      expect(hex.contains(cost.topLeft), isTrue, reason: reason);
      expect(hex.contains(cost.bottomRight), isTrue, reason: reason);
      if (!kIsWeb) {
        // The pill keeps most of its type size; the banded Spawn strip may
        // rescale the cost to stay inside the hex clip but stays legible.
        expect(shrink(tester, build), greaterThan(.65), reason: reason);
        expect(shrink(tester, spawn), greaterThan(.69), reason: reason);
      }
      expect(tester.takeException(), isNull, reason: reason);
    }
  });

  testWidgets(
    'keeps four bays plus Spawn with one hint row in both orientations',
    (tester) async {
      final state = _stateWith();
      for (final size in const [Size(360, 640), Size(874, 402)]) {
        await _pumpMineSite(
          tester,
          size: size,
          view: _siteView(state),
          dock: _dockView(state),
        );
        for (final bay in DockBayId.values) {
          expect(find.byKey(ValueKey<String>(bay.name)), findsOneWidget);
        }
        expect(find.byKey(const Key('fleet-dock-spawn')), findsOneWidget);
      }
      // The landscape vertical rail carries no hint row at all.
      expect(find.byKey(const Key('fleet-dock-hint')), findsNothing);
    },
  );

  testWidgets('renders the resolved dock hint without a selection branch', (
    tester,
  ) async {
    final state = _stateWith(landing: _progress(commissioned: true));
    await _pumpMineSite(tester, view: _siteView(state), dock: _dockView(state));
    expect(find.text('TAP A RIG, THEN A HIGHLIGHTED CELL'), findsOneWidget);

    await _pumpMineSite(
      tester,
      view: _siteView(state, selectedBayId: DockBayId.b1),
      dock: _dockView(state, selectedBayId: DockBayId.b1),
    );
    expect(find.text('DEPLOY · UPGRADE · MERGE'), findsOneWidget);
  });

  testWidgets(
    'strengthens compatible merge-target chrome over normal occupied bays',
    (tester) async {
      final initial = _stateWith(landing: _progress(commissioned: true));
      // b3 gains a T2 rig: occupied, but not a merge target for the selected
      // T1 in b1 (the other T1 sits in b2).
      final state = initial.copyWith(
        docks: {
          ...initial.docks,
          MiningPlanetId.homeworld: {
            ...initial.docks[MiningPlanetId.homeworld]!,
            DockBayId.b3: RigTier.t2,
          },
        },
      );
      await _pumpMineSite(
        tester,
        view: _siteView(state, selectedBayId: DockBayId.b1),
        dock: _dockView(state, selectedBayId: DockBayId.b1),
      );

      MiningHex hexOf(DockBayId id) => tester.widget<MiningHex>(
        find.ancestor(
          of: find.byKey(ValueKey<String>(id.name)),
          matching: find.byType(MiningHex),
        ),
      );
      final target = hexOf(DockBayId.b2);
      final normal = hexOf(DockBayId.b3);
      expect(target.fill.a, greaterThan(normal.fill.a));
      expect(target.border.a, greaterThan(normal.border.a));
    },
  );

  testWidgets('keeps the dock hint inside max lines at 360x640', (
    tester,
  ) async {
    final state = _stateWith(landing: _progress(commissioned: true));
    await _pumpMineSite(
      tester,
      size: const Size(360, 640),
      view: _siteView(state, selectedBayId: DockBayId.b1),
      dock: _dockView(state, selectedBayId: DockBayId.b1),
    );

    final hint = find.byKey(const Key('fleet-dock-hint'));
    expect(tester.widget<Text>(hint).maxLines, 3);
    final paragraph = tester.renderObject<RenderParagraph>(hint);
    expect(paragraph.didExceedMaxLines, isFalse);
  });

  testWidgets('bounds the depth rail between cargo and the Sell column', (
    tester,
  ) async {
    final state = _stateWith(landing: _progress(commissioned: true));
    await _pumpMineSite(
      tester,
      size: const Size(390, 844),
      view: _siteView(state),
      dock: _dockView(state),
    );

    final cargo = tester.getRect(find.byKey(const Key('mine-site-cargo')));
    final sell = _sellControlRect(tester);
    final rail = tester.getRect(find.byKey(const Key('mining-depth-rail')));
    expect(rail.top, greaterThanOrEqualTo(cargo.bottom));
    expect(rail.bottom, lessThanOrEqualTo(sell.top));

    final buttons = [
      for (final band in MiningBand.values)
        tester.getRect(find.byKey(Key('mining-depth-rail-${band.name}'))),
    ];
    for (final button in buttons) {
      expect(button.width, greaterThanOrEqualTo(44));
      expect(button.height, greaterThanOrEqualTo(44 - .01));
      expect(rail.contains(button.topLeft), isTrue);
      expect(
        rail.contains(button.bottomRight - const Offset(0.1, 0.1)),
        isTrue,
      );
    }
    for (var i = 0; i < buttons.length; i++) {
      expect(buttons[i].overlaps(cargo), isFalse, reason: 'button $i vs cargo');
      expect(buttons[i].overlaps(sell), isFalse, reason: 'button $i vs sell');
      for (var j = i + 1; j < buttons.length; j++) {
        expect(
          buttons[i].overlaps(buttons[j]),
          isFalse,
          reason: 'buttons $i and $j overlap',
        );
      }
    }
  });

  for (final size in const [Size(360, 640), Size(390, 844), Size(430, 932)]) {
    testWidgets('physically scrolls and taps (11,21) above Sell at '
        '${size.width.toInt()}x${size.height.toInt()}', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      tester.view.padding = const FakeViewPadding(top: 47, bottom: 34);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        tester.view.resetPadding();
      });
      final taps = <MiningGridCell>[];
      const bottomRight = MiningGridCell(11, 21);
      expect(
        deployableMiningCells(_landingDefinition, openBands: 2),
        contains(bottomRight),
        reason: 'the bottom-right pocket perimeter cell must be legal',
      );
      final state = _stateWith(
        cash: 412,
        landing: _progress(
          mines: _seamsHistory,
          rigs: const [MiningRigPlacement(tier: RigTier.t1, cell: bottomRight)],
        ),
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(brightness: Brightness.dark, fontFamily: 'Orbitron'),
          builder: (context, child) {
            final media = MediaQuery.of(context);
            return MediaQuery(
              data: media.copyWith(textScaler: const TextScaler.linear(1.3)),
              child: Material(type: MaterialType.transparency, child: child!),
            );
          },
          home: MineSiteScreen(
            view: _siteView(state),
            fleetDock: _dockView(state),
            cash: 412,
            onGridCellTap: taps.add,
            onBayTap: (_) {},
            onSpawnRig: () {},
            onBuildRig: (_) {},
            onSellCargo: () {},
            onBack: () {},
            onSettings: () {},
          ),
        ),
      );
      await tester.pump();

      final sell = _sellControlRect(tester);
      final cargo = tester.getRect(find.byKey(const Key('mine-site-cargo')));
      expect(tester.takeException(), isNull);

      final rail = tester.getRect(find.byKey(const Key('mining-depth-rail')));
      expect(rail.top, greaterThanOrEqualTo(cargo.bottom));
      // The compact fallback may share Sell's vertical strip when it moves
      // below the grid, but it must remain geometrically clear of the control.
      expect(rail.overlaps(sell), isFalse, reason: 'rail $rail Sell $sell');
      final buttons = [
        for (final band in MiningBand.values.reversed)
          tester.getRect(find.byKey(Key('mining-depth-rail-${band.name}'))),
      ];
      for (final button in buttons) {
        expect(button.width, greaterThanOrEqualTo(44 - .01));
        expect(button.height, greaterThanOrEqualTo(44 - .01));
        for (final chrome in _hudRects(tester)) {
          expect(button.overlaps(chrome), isFalse, reason: 'button vs $chrome');
        }
      }
      for (var i = 0; i < buttons.length; i++) {
        for (var j = i + 1; j < buttons.length; j++) {
          expect(
            buttons[i].overlaps(buttons[j]),
            isFalse,
            reason: 'rail targets $i and $j overlap at $size',
          );
        }
      }
      if (rail.height >= 176) {
        expect(
          buttons.map((rect) => rect.left).toSet(),
          hasLength(1),
          reason: 'four targets fit in one column at $size',
        );
        expect(buttons[1].top - buttons[0].top, greaterThanOrEqualTo(44));
      } else {
        // Measured 360x640 / 1.3 / top 47 / bottom 34 constraint: four 44dp
        // targets need 176dp but the clear cargo-to-Sell band is only 108dp
        // (155dp with just the bottom inset). Keep four independent targets
        // high in one horizontal row, leaving the band below clear.
        expect(
          176 - rail.height,
          greaterThan(0),
          reason: 'clear band ${rail.height}dp measured; 176dp required',
        );
        expect(rail.height, 44);
        expect(buttons.map((rect) => rect.top).toSet(), hasLength(1));
        expect(buttons.map((rect) => rect.left).toSet(), hasLength(4));
      }
      final hud = _hudRects(tester);
      for (var i = 0; i < hud.length; i++) {
        for (var j = i + 1; j < hud.length; j++) {
          expect(hud[i].overlaps(hud[j]), isFalse, reason: '$i vs $j');
        }
      }

      // Real scroll physics to the maximum extent, then a physical tap on
      // the bottom-right pocket rig (11,21). Scroll up first so the down drag
      // also works when the initial frame already sits at the bottom, and
      // stop just short of the edge so the transient overscroll stretch never
      // distorts the scene; the final jump pins the exact extent.
      final scroll = find.byKey(const Key('mining-grid-scroll'));
      await tester.drag(scroll, const Offset(0, 200));
      await tester.pump();
      final position = _scrollPosition(tester);
      final delta = position.maxScrollExtent - position.pixels;
      if (delta > 48) {
        await tester.drag(scroll, Offset(0, -(delta - 24)));
        await tester.pump();
      }
      position.jumpTo(position.maxScrollExtent);
      await tester.pump();
      final bottom = _cellPoint(tester, bottomRight);
      expect(
        bottom.dy,
        lessThan(sell.top),
        reason: 'the bottom row must clear Sell at maximum scroll',
      );
      final surface = tester.getRect(
        find.byKey(const Key('mining-grid-surface')),
      );
      final scale = surface.width / miningGridSceneWidth;
      final cellSize = miningGridCellSize * scale;
      final cellRect = Rect.fromCenter(
        center: bottom,
        width: cellSize,
        height: cellSize,
      );
      final visible = cellRect.intersect(
        tester.getRect(find.byKey(const Key('mining-grid-map'))),
      );
      var blocked = 0.0;
      for (final chrome in [..._hudRects(tester), rail]) {
        final overlap = cellRect.intersect(chrome);
        if (overlap.width > 0 && overlap.height > 0) {
          blocked += overlap.width * overlap.height;
        }
      }
      final unobstructed = visible.width * visible.height - blocked;
      expect(
        unobstructed,
        greaterThanOrEqualTo(visible.width * visible.height - .01),
        reason:
            'the bottom-right cell must sit fully clear of chrome, '
            'not just a sliver: $cellRect',
      );
      // A thin blocked strip can leave area without a contiguous target:
      // merge the blocked spans at the cell's vertical centre and require a
      // contiguous 44dp clear span, not just 44dp of clear width in total.
      final centerY = bottom.dy;
      final spans = <({double left, double right})>[
        for (final chrome in [..._hudRects(tester), rail])
          if (chrome.top < centerY && chrome.bottom > centerY)
            (
              left: math.max(cellRect.left, chrome.left),
              right: math.min(cellRect.right, chrome.right),
            ),
      ]..sort((a, b) => a.left.compareTo(b.left));
      var clearSpan = 0.0;
      var cursor = cellRect.left;
      for (final span in spans) {
        clearSpan = math.max(clearSpan, span.left - cursor);
        cursor = math.max(cursor, span.right);
      }
      clearSpan = math.max(clearSpan, cellRect.right - cursor);
      expect(
        clearSpan,
        greaterThanOrEqualTo(cellSize - .01),
        reason:
            'no contiguous clear width across the cell at its centre: $cellRect',
      );

      // Direct center tap: the compact rail must not intercept the legal
      // bottom-right cell's normal target.
      taps.clear();
      await tester.tapAt(bottom);
      await tester.pump();
      expect(taps, <MiningGridCell>[bottomRight]);

      // The right edge likewise remains reachable beside the rail.
      taps.clear();
      await tester.tapAt(Offset(cellRect.right - 2, bottom.dy));
      await tester.pump();
      expect(taps, <MiningGridCell>[bottomRight]);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
    'keeps the 360 bottom-right rig clear of Sell at the Pockets stop and '
    'maximum scroll',
    (tester) async {
      final taps = <MiningGridCell>[];
      var sold = false;
      const bottomRight = MiningGridCell(11, 21);
      expect(
        deployableMiningCells(_landingDefinition, openBands: 4),
        contains(bottomRight),
        reason: 'the tapped bottom-right pocket perimeter cell must be legal',
      );
      final state = _stateWith(
        cash: 412,
        landing: _progress(
          commissioned: true,
          rigs: const [
            MiningRigPlacement(tier: RigTier.t1, cell: MiningGridCell(0, 21)),
            MiningRigPlacement(tier: RigTier.t1, cell: MiningGridCell(2, 21)),
            MiningRigPlacement(tier: RigTier.t1, cell: MiningGridCell(7, 21)),
            MiningRigPlacement(tier: RigTier.t1, cell: MiningGridCell(11, 21)),
          ],
        ),
      );
      await _pumpMineSite(
        tester,
        size: const Size(360, 640),
        textScale: 1,
        view: _siteView(state),
        dock: _dockView(state),
        onGridCellTap: taps.add,
        onSellCargo: () => sold = true,
      );

      Future<void> expectBottomRightClear() async {
        final sell = _sellControlRect(tester);
        final hint = tester.getRect(find.byKey(const Key('fleet-dock-hint')));
        const bottomRight = MiningGridCell(11, 21);
        final center = _cellPoint(tester, bottomRight);
        final surface = tester.getRect(
          find.byKey(const Key('mining-grid-surface')),
        );
        final cellSize = surface.width / MiningContentRegistry.mineGridWidth;
        final cellRect = Rect.fromCenter(
          center: center,
          width: cellSize,
          height: cellSize,
        );
        expect(
          cellRect.overlaps(sell),
          isFalse,
          reason: 'bottom-right cell $cellRect must clear Sell $sell',
        );
        expect(
          cellRect.overlaps(hint),
          isFalse,
          reason: 'bottom-right cell $cellRect must clear the dock hint $hint',
        );
        taps.clear();
        sold = false;
        await tester.tapAt(center);
        await tester.pump();
        expect(taps, <MiningGridCell>[bottomRight]);
        expect(sold, isFalse);
      }

      await tester.tap(find.byKey(const Key('mining-depth-rail-pockets')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      await expectBottomRightClear();

      final position = _scrollPosition(tester);
      position.jumpTo(position.maxScrollExtent);
      await tester.pump();
      await expectBottomRightClear();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'keeps deposit slot labels clear of the depth rail and portrait chrome',
    (tester) async {
      final state = _stateWith(
        landing: _progress(
          mines: _seamsHistory,
          rigs: const [
            MiningRigPlacement(tier: RigTier.t1, cell: MiningGridCell(7, 21)),
          ],
        ),
      );
      final view = _siteView(state);

      Future<void> expectLabelsClear(Size size, {required bool pockets}) async {
        await _pumpMineSite(
          tester,
          size: size,
          textScale: 1,
          view: view,
          dock: _dockView(state),
        );
        if (pockets) {
          await tester.tap(find.byKey(const Key('mining-depth-rail-pockets')));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 600));
        }
        void checkLabels({bool includeBack = true}) {
          final back = tester.any(find.byKey(const Key('mine-site-back')))
              ? tester.getRect(find.byKey(const Key('mine-site-back')))
              : Rect.zero;
          // Twelve columns put the rightmost seam and pocket under the rail
          // column at some scrolls. Slot labels stay strictly clear of the
          // painted marker discs everywhere; only an all-corners-hit-blocked
          // label may keep the invisible 44dp target overlap, and the HP
          // exception stays gated on the rebuilt fallback search. Back
          // clearance stays asserted here.
          _expectSlotLabelsSafe(
            tester,
            view: view,
            size: size,
            content: _content,
            allowHitOverlap: true,
          );
          final viewport = Offset.zero & size;
          for (final site
              in _content.site(MiningSiteId.landingBasin).deposits) {
            final key = Key(
              'mining-deposit-slots-${site.x}-${site.y}-${site.size}',
            );
            if (!tester.any(find.byKey(key))) continue;
            final rect = tester.getRect(find.byKey(key));
            if (!rect.overlaps(viewport)) continue;
            expect(
              !includeBack || back.isEmpty || !rect.overlaps(back),
              isTrue,
              reason: 'label $key $rect overlaps Back $back at $size',
            );
          }
        }

        checkLabels();
        if (pockets) {
          final position = _scrollPosition(tester);
          position.jumpTo(position.maxScrollExtent);
          await tester.pump();
          checkLabels();
          if (size == const Size(390, 730)) {
            // Sweep the whole rail range at the regression size; the marker
            // discs cross every deposit edge as the map scrolls.
            final max = position.maxScrollExtent;
            for (var offset = 0.0; offset <= max; offset += 12) {
              position.jumpTo(offset);
              await tester.pump();
              // The sweep targets the rail/marker finding; Back clearance is
              // asserted at the sampled positions above.
              checkLabels(includeBack: false);
            }
            position.jumpTo(max);
            await tester.pump();
            checkLabels();
          }
        }
        expect(tester.takeException(), isNull);
      }

      await expectLabelsClear(const Size(390, 844), pockets: false);
      await expectLabelsClear(const Size(360, 640), pockets: true);
      await expectLabelsClear(const Size(390, 730), pockets: true);
      // Landscape caverns narrower than the screen: the depth rail is inside
      // the map's own width, not at the screen's right edge.
      await expectLabelsClear(const Size(590, 390), pockets: true);
      await expectLabelsClear(const Size(500, 300), pockets: true);
    },
  );

  testWidgets('keeps slot labels scroll-aware and clear at fresh 390x730', (
    tester,
  ) async {
    final state = _stateWith(
      landing: _progress(
        mines: _seamsHistory,
        rigs: const [
          MiningRigPlacement(tier: RigTier.t1, cell: MiningGridCell(0, 21)),
          MiningRigPlacement(tier: RigTier.t1, cell: MiningGridCell(2, 19)),
          MiningRigPlacement(tier: RigTier.t1, cell: MiningGridCell(7, 21)),
        ],
      ),
    );
    final view = _siteView(state);
    await _pumpMineSite(
      tester,
      size: const Size(390, 730),
      textScale: 1,
      freshMount: true,
      view: view,
      dock: _dockView(state),
    );

    Future<void> check() async {
      // The wider geometry parks the rightmost seam/pocket under the rail
      // column at some scrolls. Slot labels stay strictly marker-clear;
      // only an all-corners-hit-blocked label keeps the invisible target
      // overlap, and the HP exception stays gated on the rebuilt fallback
      // search.
      _expectSlotLabelsSafe(
        tester,
        view: view,
        size: const Size(390, 730),
        content: _content,
        allowHitOverlap: true,
      );
    }

    await tester.tap(find.byKey(const Key('mining-depth-rail-pockets')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    await check();

    final position = _scrollPosition(tester);
    position.jumpTo(position.maxScrollExtent);
    await tester.pump();
    await check();

    position.jumpTo(position.maxScrollExtent / 2);
    await tester.pump();
    await check();
    // Sweep the whole rail range: the marker discs move across deposits as the
    // map scrolls, so three sampled stops cannot prove both readouts stay
    // clear. 12dp steps catch a marker crossing a 48dp cell edge.
    final max = position.maxScrollExtent;
    for (var offset = 0.0; offset <= max; offset += 12) {
      position.jumpTo(offset);
      await tester.pump();
      await check();
    }
    position.jumpTo(max);
    await tester.pump();
    await check();
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'prefers a painted-marker-clear corner at 390x680 when all hit targets '
    'collide',
    (tester) async {
      final state = _stateWith(
        landing: _progress(
          mines: _seamsHistory,
          rigs: const [
            MiningRigPlacement(tier: RigTier.t1, cell: MiningGridCell(7, 21)),
          ],
        ),
      );
      final view = _siteView(state);
      await _pumpMineSite(
        tester,
        size: const Size(390, 680),
        textScale: 1,
        freshMount: true,
        view: view,
        dock: _dockView(state),
      );
      await tester.tap(find.byKey(const Key('mining-depth-rail-pockets')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      final position = _scrollPosition(tester);
      position.jumpTo(position.maxScrollExtent);
      await tester.pump();
      _expectSlotLabelsSafe(
        tester,
        view: view,
        size: const Size(390, 680),
        content: _content,
        allowHitOverlap: true,
      );
      // Demonstrate the all-corners-hit-blocked fallback on a real painted
      // label: sweep until a visible slot label overlaps a rail hit target,
      // then prove the acceptance precondition (every padded corner of that
      // label is hit-rect-blocked) and that it still clears every painted
      // marker disc.
      final hitTargets = [
        for (final band in MiningBand.values)
          tester.getRect(find.byKey(Key('mining-depth-rail-${band.name}'))),
      ];
      final discs = [
        for (final band in MiningBand.values)
          tester.getRect(find.byKey(Key('mining-depth-disc-${band.name}'))),
      ];
      Rect? blockedLabel;
      String? blockedSuffix;
      for (
        var offset = position.maxScrollExtent;
        offset >= 0 && blockedLabel == null;
        offset -= 12
      ) {
        position.jumpTo(offset);
        await tester.pump();
        for (final deposit
            in _content.site(MiningSiteId.landingBasin).deposits) {
          final key = Key(
            'mining-deposit-slots-${deposit.x}-${deposit.y}-${deposit.size}',
          );
          if (!tester.any(find.byKey(key))) continue;
          final label = tester.getRect(find.byKey(key));
          if (!label.overlaps(Offset.zero & const Size(390, 680))) continue;
          if (!hitTargets.any((target) => label.overlaps(target))) continue;
          blockedLabel = label;
          blockedSuffix = '${deposit.x}-${deposit.y}-${deposit.size}';
          break;
        }
      }
      expect(
        blockedLabel,
        isNotNull,
        reason:
            'no all-corners-hit-blocked label exists at 390x680 to '
            'demonstrate the fallback',
      );
      final chrome = tester.getRect(
        find.byKey(Key('mining-deposit-chrome-$blockedSuffix')),
      );
      // The four padded-corner candidate rects production scans (same rule
      // as the helper: corners of the padded footprint, blockers deflated so
      // float noise cannot fake a clear corner).
      final surface = tester.getRect(
        find.byKey(const Key('mining-grid-surface')),
      );
      final inner = chrome.deflate(2 * surface.width / miningGridSceneWidth);
      final corners = [
        Rect.fromLTWH(
          inner.left,
          inner.top,
          blockedLabel!.width,
          blockedLabel.height,
        ),
        Rect.fromLTWH(
          inner.right - blockedLabel.width,
          inner.top,
          blockedLabel.width,
          blockedLabel.height,
        ),
        Rect.fromLTWH(
          inner.left,
          inner.bottom - blockedLabel.height,
          blockedLabel.width,
          blockedLabel.height,
        ),
        Rect.fromLTWH(
          inner.right - blockedLabel.width,
          inner.bottom - blockedLabel.height,
          blockedLabel.width,
          blockedLabel.height,
        ),
      ];
      for (final corner in corners) {
        expect(
          hitTargets.any((target) => corner.overlaps(target.deflate(.6))),
          isTrue,
          reason:
              'demonstrated fallback label $blockedLabel must have every '
              'padded corner hit-blocked ($corner)',
        );
      }
      for (final disc in discs) {
        expect(
          blockedLabel.overlaps(disc),
          isFalse,
          reason:
              'demonstrated fallback label $blockedLabel must still '
              'clear painted marker $disc',
        );
      }
      expect(tester.takeException(), isNull);
    },
  );

  for (final scale in const [1.0, 1.3]) {
    for (final dry in const [false, true]) {
      testWidgets(
        'keeps ${dry ? 'dry' : 'working'} rightmost-pocket HP chrome clear '
        'at the framed pocket offset at 390x730 text $scale',
        (tester) async {
          // The one legal rig occupies a unique perimeter cell of the
          // rightmost pocket: (11,21), the bottom row below (11,20). The
          // mines keep the valid open-Motherlode history with only that
          // pocket customized, so the commissioned save stays strictly
          // valid with all four bands open.
          const rigCell = MiningGridCell(11, 21);
          final state = _stateWith(
            landing: _progress(
              commissioned: true,
              mines: _rightPocketMines(dry: dry),
              rigs: const [MiningRigPlacement(tier: RigTier.t1, cell: rigCell)],
            ),
          );
          final view = _siteView(state);
          expect(
            uniqueAdjacentDeposit(
              deposits: _landingDefinition.deposits,
              cell: rigCell,
            ),
            _rightPocket,
            reason: 'the rig must sit beside the rightmost pocket itself',
          );
          await _pumpMineSite(
            tester,
            size: const Size(390, 730),
            textScale: scale,
            freshMount: true,
            view: view,
            dock: _dockView(state),
          );
          const size = Size(390, 730);
          final rightSuffix =
              '${_rightPocket.x}-${_rightPocket.y}-${_rightPocket.size}';
          final hpKey = Key('mining-deposit-hp-$rightSuffix');
          final slotKey = Key('mining-deposit-slots-$rightSuffix');
          final neighbor = _landingDefinition.deposits.firstWhere(
            (deposit) => deposit.size == 1 && deposit.x == 9,
          );
          final neighborKey = Key(
            'mining-deposit-chrome-${neighbor.x}-${neighbor.y}-${neighbor.size}',
          );

          Rect rigCellRect() {
            final surface = tester.getRect(
              find.byKey(const Key('mining-grid-surface')),
            );
            final cellSize =
                surface.width / MiningContentRegistry.mineGridWidth;
            return Rect.fromLTWH(
              surface.left + rigCell.x * cellSize,
              surface.top + rigCell.y * cellSize,
              cellSize,
              cellSize,
            );
          }

          // At a clear viewing offset the HP/countdown block is fully
          // inside the viewport and clear of every fixed chrome rect,
          // painted marker, its slot label, the neighboring pocket's
          // footprint and the occupied legal neighbour rig cell.
          void expectClearFrame(String frame, Size frameSize) {
            final hp = tester.getRect(find.byKey(hpKey));
            final rigRect = rigCellRect();
            expect(
              hp.left >= 0 &&
                  hp.top >= 0 &&
                  hp.right <= frameSize.width &&
                  hp.bottom <= frameSize.height,
              isTrue,
              reason: '$frame HP $hp must sit fully inside the viewport',
            );
            for (final chrome in [
              ..._hudRects(tester),
              _sellControlRect(tester),
              tester.getRect(find.byKey(const Key('mining-depth-rail'))),
            ]) {
              expect(
                hp.overlaps(chrome),
                isFalse,
                reason: '$frame HP $hp overlaps fixed chrome $chrome',
              );
            }
            for (final band in MiningBand.values) {
              final disc = tester.getRect(
                find.byKey(Key('mining-depth-disc-${band.name}')),
              );
              expect(
                hp.overlaps(disc),
                isFalse,
                reason: '$frame HP $hp overlaps painted marker $disc',
              );
            }
            expect(
              hp.overlaps(tester.getRect(find.byKey(slotKey))),
              isFalse,
              reason: '$frame HP $hp overlaps its own slot label',
            );
            expect(
              hp.overlaps(tester.getRect(find.byKey(neighborKey))),
              isFalse,
              reason: '$frame HP $hp overlaps the neighbouring pocket',
            );
            expect(
              hp.overlaps(rigRect),
              isFalse,
              reason: '$frame HP $hp overlaps the rig cell $rigRect',
            );
          }

          // The production pockets jump is the clear framed viewing offset.
          await tester.tap(find.byKey(const Key('mining-depth-rail-pockets')));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 600));
          expect(find.byKey(hpKey), findsOneWidget);
          expect(find.byKey(slotKey), findsOneWidget);
          expectClearFrame('pockets jump', size);

          // Maximum scroll keeps the same clearance.
          final position = _scrollPosition(tester);
          position.jumpTo(position.maxScrollExtent);
          await tester.pump();
          expectClearFrame('max scroll', size);

          // Intermediate offsets sweep the crossing region under the rail
          // with the strict helper gate: any HP-vs-marker overlap there
          // fails unless it is the rightmost pocket's and the rebuilt
          // fallback search — fed the live viewport insets and render
          // bounds — has no marker-clear placement left, and any label hit
          // overlap must have all four padded corners blocked. Authored
          // viewports are additionally held to the strict Case B verdict:
          // zero HP-vs-marker overlaps at every reachable offset, so the
          // brief's exception never fires on authored geometry.
          Future<void> sweepCrossingRegion(
            ScrollPosition sweepPosition,
            Size sweepSize,
          ) async {
            for (
              var offset = 0.0;
              offset <= sweepPosition.maxScrollExtent;
              offset += 12
            ) {
              sweepPosition.jumpTo(offset);
              await tester.pump();
              if (!tester.any(find.byKey(hpKey))) continue;
              final hp = tester.getRect(find.byKey(hpKey));
              for (final band in MiningBand.values) {
                final disc = tester.getRect(
                  find.byKey(Key('mining-depth-disc-${band.name}')),
                );
                expect(
                  hp.overlaps(disc),
                  isFalse,
                  reason:
                      'rightmost-pocket HP $hp overlaps painted marker $disc '
                      'at offset $offset of $sweepSize — no authored '
                      'viewport produces a blocked crossing',
                );
              }
              _expectSlotLabelsSafe(
                tester,
                view: view,
                size: sweepSize,
                content: _content,
                allowHitOverlap: true,
              );
            }
          }

          await sweepCrossingRegion(position, size);

          // Same state at the zero-inset 360x640 viewport keeps the same
          // strictness across its whole scroll range.
          await _pumpMineSite(
            tester,
            size: const Size(360, 640),
            textScale: scale,
            freshMount: true,
            view: view,
            dock: _dockView(state),
          );
          final narrowPosition = _scrollPosition(tester);
          await sweepCrossingRegion(narrowPosition, const Size(360, 640));
          expect(tester.takeException(), isNull);
        },
      );
    }
  }

  testWidgets(
    'keeps the dry rightmost seam HP chrome clear of the rail discs at '
    '360x640 offset 400 with both perimeter rows staffed',
    (tester) async {
      // Reviewer's exact conditions: 360x640 with zero insets at scroll
      // offset 400. The dry rightmost seam (10,15) needs a 13.8dp block that
      // cannot fit the 11.3dp gaps between the four 30dp discs; the inside
      // strip is under 30px and the capped gutter shift still intersects the
      // discs. Legal perimeter rigs at (10,14) and (10,17) occupy the middle
      // column of both adjacent rows, so the row fallback must slide the
      // block into the free sub-span of a row instead of falling through
      // with the blocked position. The seam exception is pockets-only, so a
      // marker overlap here is a defect.
      const rigAbove = MiningGridCell(10, 14);
      const rigBelow = MiningGridCell(10, 17);
      final seamDeposit = _landingDefinition.deposits.firstWhere(
        (deposit) => deposit.size == 2 && deposit.x == 10 && deposit.y == 15,
      );
      final seamIndex = _landingDefinition.deposits.indexOf(seamDeposit);
      final mines = openMotherlodeHistory(_landingDefinition);
      mines[seamIndex] = MineProgress(
        remainingHp: 0,
        refillAtUtc: _start.add(const Duration(hours: 1)),
        everExhausted: true,
      );
      final state = _stateWith(
        landing: _progress(
          commissioned: true,
          mines: mines,
          rigs: const [
            MiningRigPlacement(tier: RigTier.t1, cell: rigAbove),
            MiningRigPlacement(tier: RigTier.t1, cell: rigBelow),
          ],
        ),
      );
      for (final cell in [rigAbove, rigBelow]) {
        expect(
          uniqueAdjacentDeposit(
            deposits: _landingDefinition.deposits,
            cell: cell,
          ),
          seamDeposit,
          reason:
              'the blocking rigs must sit on legal perimeter cells of the '
              'rightmost seam itself',
        );
      }
      await _pumpMineSite(
        tester,
        size: const Size(360, 640),
        textScale: 1.0,
        freshMount: true,
        view: _siteView(state),
        dock: _dockView(state),
      );
      const suffix = '10-15-2';
      final hpKey = Key('mining-deposit-hp-$suffix');
      _scrollPosition(tester).jumpTo(400);
      await tester.pump();
      expect(find.byKey(hpKey), findsOneWidget);
      final hp = tester.getRect(find.byKey(hpKey));
      expect(
        hp.left >= 0 && hp.right <= 360 && hp.top >= 0 && hp.bottom <= 640,
        isTrue,
        reason: 'seam HP $hp must sit fully inside the viewport',
      );
      for (final band in MiningBand.values) {
        final disc = tester.getRect(
          find.byKey(Key('mining-depth-disc-${band.name}')),
        );
        expect(
          hp.overlaps(disc),
          isFalse,
          reason:
              'dry rightmost-seam HP $hp overlaps painted marker $disc at '
              'offset 400 — the marker-crossing exception is pockets-only',
        );
      }
      expect(
        hp.overlaps(
          tester.getRect(find.byKey(Key('mining-deposit-slots-$suffix'))),
        ),
        isFalse,
        reason: 'seam HP $hp must still clear its own slot label',
      );
      final surface = tester.getRect(
        find.byKey(const Key('mining-grid-surface')),
      );
      final cellSize = surface.width / MiningContentRegistry.mineGridWidth;
      for (final cell in [rigAbove, rigBelow]) {
        final rigRect = Rect.fromLTWH(
          surface.left + cell.x * cellSize,
          surface.top + cell.y * cellSize,
          cellSize,
          cellSize,
        );
        expect(
          hp.overlaps(rigRect),
          isFalse,
          reason: 'seam HP $hp must not cover the rig cell $rigRect',
        );
      }
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'keeps the working rightmost seam HP block full-width in the row above '
    'at 360x640 scene top -255',
    (tester) async {
      // Fix wave 1d reference frame (controller evidence B3): 360x640 with
      // zero insets, scrolled so the scene top sits at -255 CSS and row 15's
      // top at y = 195. The working rightmost seam (10,15) is full HP with
      // no rig on it. The accepted build placed its HP block full-width in
      // the row above (row 14), between the sparkle and L discs; a narrowed
      // placement beside the rail discs is the wave regression.
      final state = _stateWith(
        landing: _progress(
          commissioned: true,
          mines: openMotherlodeHistory(_landingDefinition),
        ),
      );
      await _pumpMineSite(
        tester,
        size: const Size(360, 640),
        textScale: 1.0,
        freshMount: true,
        view: _siteView(state),
        dock: _dockView(state),
      );
      const suffix = '10-15-2';
      final hpKey = Key('mining-deposit-hp-$suffix');
      final position = _scrollPosition(tester);
      position.jumpTo(
        position.pixels +
            tester.getRect(find.byKey(const Key('mining-grid-surface'))).top +
            255,
      );
      await tester.pump();
      final surface = tester.getRect(
        find.byKey(const Key('mining-grid-surface')),
      );
      expect(
        surface.top,
        closeTo(-255, 0.75),
        reason: 'the reference frame scrolls the scene top to -255 CSS',
      );
      final scale = surface.width / miningGridSceneWidth;
      final cellScreen = miningGridCellSize * scale;
      expect(find.byKey(hpKey), findsOneWidget);
      final hp = tester.getRect(find.byKey(hpKey));
      expect(
        hp.left >= 0 && hp.right <= 360 && hp.top >= 0 && hp.bottom <= 640,
        isTrue,
        reason: 'seam HP $hp must sit fully inside the viewport',
      );
      // Full-width: the padded footprint width, never a narrowed candidate.
      final fullWidth = 2 * cellScreen - 4 * scale;
      expect(
        hp.width,
        closeTo(fullWidth, 0.25),
        reason:
            'working rightmost-seam HP $hp must be full-width '
            '($fullWidth) at scene top -255 — a narrowed candidate must '
            'rank behind the full-width row placement',
      );
      // The block lies in the row above the footprint (row 14).
      final rowAboveTop = surface.top + 14 * cellScreen;
      expect(
        hp.top >= rowAboveTop - 0.5 &&
            hp.bottom <= rowAboveTop + cellScreen + 0.5,
        isTrue,
        reason:
            'seam HP $hp must sit inside the row above the footprint '
            '(${rowAboveTop.toStringAsFixed(1)}..${(rowAboveTop + cellScreen).toStringAsFixed(1)})',
      );
      for (final band in MiningBand.values) {
        final disc = tester.getRect(
          find.byKey(Key('mining-depth-disc-${band.name}')),
        );
        expect(
          hp.overlaps(disc),
          isFalse,
          reason:
              'full-width rightmost-seam HP $hp overlaps painted marker '
              '$disc at scene top -255',
        );
      }
      expect(
        hp.overlaps(
          tester.getRect(find.byKey(Key('mining-deposit-slots-$suffix'))),
        ),
        isFalse,
        reason: 'seam HP $hp must still clear its own slot label',
      );
      expect(tester.takeException(), isNull);
    },
  );

  for (final dry in const [false, true]) {
    testWidgets(
      'keeps the ${dry ? 'dry' : 'working'} staffed leftmost pocket HP chrome '
      'clear of the compact-strip Motherlode disc at 360x640 safe insets '
      'offset 462',
      (tester) async {
        // Reviewer's exact conditions: 360x640 with 24/48 safe-area insets
        // at scroll offset 462. Pocket (0,20) sits directly behind the
        // compact rail strip's Motherlode disc, a legal rig at (0,19)
        // blocks the row above, the row below fails the fixed-chrome bound
        // and the leftward gutter shift cannot stay on screen. The ruled
        // compact-strip graze covers the 1x1 slot label only — the HP
        // block must still find a marker-clear placement.
        const rigCell = MiningGridCell(0, 19);
        // Built through the shared valid-history helper: the refilled
        // working pocket keeps its exhaustion mark, so the band derivation
        // stays valid (repository rule) — a hand-edited `MineProgress(300)`
        // would erase the mark and close the seams under the deeper
        // exhaustion history.
        final mines = _edgePocketMines(_leftPocketIndex, dry: dry);
        final state = _stateWith(
          landing: _progress(
            commissioned: true,
            mines: mines,
            rigs: const [MiningRigPlacement(tier: RigTier.t1, cell: rigCell)],
          ),
        );
        expect(
          uniqueAdjacentDeposit(
            deposits: _landingDefinition.deposits,
            cell: rigCell,
          ),
          _leftPocket,
          reason: 'the rig must occupy the leftmost pocket\'s legal perimeter',
        );
        await _pumpMineSite(
          tester,
          size: const Size(360, 640),
          padding: const EdgeInsets.only(top: 24, bottom: 48),
          textScale: 1.0,
          freshMount: true,
          view: _siteView(state),
          dock: _dockView(state),
        );
        const suffix = '0-20-1';
        final hpKey = Key('mining-deposit-hp-$suffix');
        _scrollPosition(tester).jumpTo(462);
        await tester.pump();
        expect(find.byKey(hpKey), findsOneWidget);
        final hp = tester.getRect(find.byKey(hpKey));
        expect(
          hp.left >= 0 && hp.right <= 360 && hp.top >= 0 && hp.bottom <= 640,
          isTrue,
          reason: 'pocket HP $hp must sit fully inside the viewport',
        );
        for (final band in MiningBand.values) {
          final disc = tester.getRect(
            find.byKey(Key('mining-depth-disc-${band.name}')),
          );
          expect(
            hp.overlaps(disc),
            isFalse,
            reason:
                'leftmost-pocket HP $hp overlaps painted marker $disc at '
                'offset 462 — the ruled compact-strip graze is slot-labels '
                'only',
          );
        }
        expect(
          hp.overlaps(
            tester.getRect(find.byKey(Key('mining-deposit-slots-$suffix'))),
          ),
          isFalse,
          reason: 'pocket HP $hp must still clear its own slot label',
        );
        final surface = tester.getRect(
          find.byKey(const Key('mining-grid-surface')),
        );
        final cellSize = surface.width / MiningContentRegistry.mineGridWidth;
        final rigRect = Rect.fromLTWH(
          surface.left + rigCell.x * cellSize,
          surface.top + rigCell.y * cellSize,
          cellSize,
          cellSize,
        );
        expect(
          hp.overlaps(rigRect),
          isFalse,
          reason: 'pocket HP $hp must not cover the rig cell $rigRect',
        );
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'keeps the leftmost pocket HP/countdown fully visible, marker-clear and '
    'inside the padded footprint at the nearby clear offset 430',
    (tester) async {
      // The Controller-Ruled exception for (0,20) at the compact strip is
      // bounded: offset 448 leaves no safe placement (see the crossing
      // characterization below), while the nearby offset 430 — where the
      // footprint sits clear of the disc band — must show the block the
      // plan's rightmost-pocket exception wording demands at a reachable
      // clear viewing offset: fully visible, marker-clear, inside the
      // padded footprint, in the working and dry/refilling states.
      const rigCell = MiningGridCell(0, 19);
      for (final dry in const [false, true]) {
        final state = _stateWith(
          landing: _progress(
            commissioned: true,
            mines: _edgePocketMines(_leftPocketIndex, dry: dry),
            rigs: const [MiningRigPlacement(tier: RigTier.t1, cell: rigCell)],
          ),
        );
        await _pumpMineSite(
          tester,
          size: const Size(360, 640),
          padding: const EdgeInsets.only(top: 24, bottom: 48),
          textScale: 1.0,
          freshMount: true,
          view: _siteView(state),
          dock: _dockView(state),
        );
        const suffix = '0-20-1';
        _scrollPosition(tester).jumpTo(430);
        await tester.pump();
        final hp = tester.getRect(find.byKey(Key('mining-deposit-hp-$suffix')));
        final footprint = tester.getRect(
          find.byKey(
            Key(
              'mining-deposit-${_leftPocket.x}-'
              '${_leftPocket.y}-${_leftPocket.size}',
            ),
          ),
        );
        // The deposit chrome pads the footprint by 2 scene units.
        final pad = 2 * footprint.width / miningGridCellSize;
        final paddedFootprint = footprint.deflate(pad);
        expect(
          hp.left >= paddedFootprint.left - .01 &&
              hp.right <= paddedFootprint.right + .01 &&
              hp.top >= paddedFootprint.top - .01 &&
              hp.bottom <= paddedFootprint.bottom + .01,
          isTrue,
          reason:
              '${dry ? 'dry' : 'working'} leftmost-pocket HP $hp must sit '
              'inside its padded footprint $paddedFootprint at the clear '
              'offset 430',
        );
        for (final band in MiningBand.values) {
          final disc = tester.getRect(
            find.byKey(Key('mining-depth-disc-${band.name}')),
          );
          expect(
            hp.overlaps(disc),
            isFalse,
            reason:
                '${dry ? 'dry' : 'working'} leftmost-pocket HP $hp overlaps '
                'painted marker $disc at the clear offset 430',
          );
        }
        final mapRect = tester.getRect(find.byType(MiningGridMap));
        expect(
          mapRect.contains(hp.topLeft) && mapRect.contains(hp.bottomRight),
          isTrue,
          reason:
              '${dry ? 'dry' : 'working'} leftmost-pocket HP $hp must be '
              'fully visible at the clear offset 430',
        );
      }
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'rules the leftmost-pocket compact-strip crossing at 360x640 safe insets '
    'offset 448 and keeps the working state marker-clear',
    (tester) async {
      // Controller Ruling on re-review finding 2: at offset 448 the dry
      // leftmost pocket has no bounded placement left — every row-19
      // candidate top sits above the fixed-chrome bound (viewportInsets
      // compose the cargo chrome; the mirror's clearsFixedChrome rejects
      // them all), the row below fails the bottom bound, and the
      // in-footprint slide candidates all overlap the parked Motherlode
      // disc — so the block keeps its preferred position and crosses the
      // disc exactly like the plan's rightmost 1x1 pocket exception. The
      // crossing is permitted ONLY under the guard: the rebuilt search
      // ([_hpSafePlacementExists], measured below) must find no safe
      // placement at this offset, and the sweep gate tolerates the overlap
      // for 0-20-1 no more than for 11-20-1. Measured: the dry preferred
      // block Rect.fromLTRB(1.1, 311.1, 28.9, 322.9) intersects the
      // Motherlode disc Rect.fromLTRB(7.0, 296.0, 37.0, 326.0); the working
      // block finds the marker-clear row placement Rect.fromLTRB(
      // 30.0, 281.1, 57.9, 288.6) beside the (0,19) rig.
      const rigCell = MiningGridCell(0, 19);
      for (final dry in const [false, true]) {
        final state = _stateWith(
          landing: _progress(
            commissioned: true,
            mines: _edgePocketMines(_leftPocketIndex, dry: dry),
            rigs: const [MiningRigPlacement(tier: RigTier.t1, cell: rigCell)],
          ),
        );
        await _pumpMineSite(
          tester,
          size: const Size(360, 640),
          padding: const EdgeInsets.only(top: 24, bottom: 48),
          textScale: 1.0,
          freshMount: true,
          view: _siteView(state),
          dock: _dockView(state),
        );
        const suffix = '0-20-1';
        _scrollPosition(tester).jumpTo(448);
        await tester.pump();
        final view = _siteView(state);
        final hp = tester.getRect(find.byKey(Key('mining-deposit-hp-$suffix')));
        final slot = tester.getRect(
          find.byKey(Key('mining-deposit-slots-$suffix')),
        );
        final discs = [
          for (final band in MiningBand.values)
            tester.getRect(find.byKey(Key('mining-depth-disc-${band.name}'))),
        ];
        final motherlode = discs[MiningBand.motherlode.index];
        final footprint = tester.getRect(
          find.byKey(
            Key(
              'mining-deposit-${_leftPocket.x}-'
              '${_leftPocket.y}-${_leftPocket.size}',
            ),
          ),
        );
        // The deposit chrome pads the footprint by 2 scene units; the row
        // search may leave it by at most the one-cell gutter.
        final pad = 2 * footprint.width / miningGridCellSize;
        final paddedFootprint = footprint.deflate(pad);
        // The capped bound still holds even where the crossing is ruled:
        // the block may cross the disc but never leaves the padded
        // footprint inflated by the one-cell gutter.
        final cappedBound = paddedFootprint.inflate(footprint.width);
        expect(
          cappedBound.contains(hp.topLeft) &&
              cappedBound.contains(hp.bottomRight),
          isTrue,
          reason:
              '${dry ? 'dry' : 'working'} leftmost-pocket HP $hp leaves the '
              'capped one-cell bound $cappedBound at offset 448',
        );
        expect(
          hp.overlaps(slot),
          isFalse,
          reason:
              '${dry ? 'dry' : 'working'} leftmost-pocket HP $hp overlaps '
              'its slot label $slot at offset 448',
        );
        final safePlacement = _hpSafePlacementExists(
          tester,
          view: view,
          mapRect: tester.getRect(find.byType(MiningGridMap)),
          viewportInsets: tester
              .widget<MiningGridMap>(find.byType(MiningGridMap))
              .viewportInsets,
          slotRect: slot,
          discs: discs,
          deposit: view.deposits.firstWhere(
            (candidate) => candidate.definition == _leftPocket,
          ),
        );
        if (dry) {
          // The ruled crossing itself, under the exact guard.
          expect(
            hp.overlaps(motherlode),
            isTrue,
            reason:
                'dry leftmost-pocket HP $hp no longer exercises the ruled '
                'crossing with the Motherlode disc $motherlode at offset '
                '448 — the characterization must keep covering it while '
                'the guard holds',
          );
          expect(
            safePlacement,
            isFalse,
            reason:
                'the crossing is permitted only while no safe marker-clear '
                'placement exists (offset 448, dry)',
          );
          // The sweep gate must tolerate exactly this guarded overlap;
          // before the ruling was encoded this call failed on 0-20-1.
          _expectSlotLabelsSafe(
            tester,
            view: view,
            size: const Size(360, 640),
            content: _content,
            allowHitOverlap: true,
          );
        } else {
          for (final disc in discs) {
            expect(
              hp.overlaps(disc),
              isFalse,
              reason:
                  'working leftmost-pocket HP $hp overlaps painted marker '
                  '$disc at offset 448 while a safe placement exists',
            );
          }
          expect(
            safePlacement,
            isTrue,
            reason:
                'the working block places marker-clear at offset 448, so '
                'the gate must find the safe placement',
          );
        }
        expect(tester.takeException(), isNull);
      }
    },
  );

  testWidgets(
    'keeps the intermediate pocket HP block within the capped one-cell '
    'gutter bound at 280x480 zero insets offset 462',
    (tester) async {
      // Breakage c reproduction (gutter cap), reviewer's exact reachable
      // configuration: 280x480, ZERO insets, text scale 1.0, dry (7,20)
      // with ONE legal rig on its unique perimeter cell (7,21), offset
      // 462. The capped adjacent-row span starts at x=140.83 (measured:
      // padded inner left 164.17 minus one 23.33dp cell), so the
      // pre-cap search's right-of-marker candidate anchored on the
      // Motherlode disc's right edge — x 109-130.67, in the 22dp gap
      // between the Motherlode disc (79-109) and the lodes disc (131-161)
      // — sits 31.8dp OUTSIDE that span. The span guards skip it, and the
      // guarded block keeps its in-footprint position instead. This test
      // pins the capped bound: the placed block must stay inside the
      // PADDED footprint inflated by at most one cell on either side (the
      // unpadded inflate would license the old x=109 winner).
      const rigCell = MiningGridCell(7, 21);
      final state = _stateWith(
        landing: _progress(
          commissioned: true,
          mines: _midPocketMines(dry: true),
          rigs: const [MiningRigPlacement(tier: RigTier.t1, cell: rigCell)],
        ),
      );
      expect(
        uniqueAdjacentDeposit(
          deposits: _landingDefinition.deposits,
          cell: rigCell,
        ),
        _midPocket,
        reason: "the rig must occupy the intermediate pocket's legal perimeter",
      );
      swallowOnlyFleetDockOverflows();
      await _pumpMineSite(
        tester,
        size: const Size(280, 480),
        textScale: 1.0,
        freshMount: true,
        view: _siteView(state),
        dock: _dockView(state),
      );
      const suffix = '7-20-1';
      _scrollPosition(tester).jumpTo(462);
      await tester.pump();
      final hp = tester.getRect(find.byKey(Key('mining-deposit-hp-$suffix')));
      final footprint = tester.getRect(
        find.byKey(
          Key(
            'mining-deposit-${_midPocket.x}-'
            '${_midPocket.y}-${_midPocket.size}',
          ),
        ),
      );
      // The deposit chrome pads the footprint by 2 scene units; the row
      // search may leave the padded footprint by at most the one-cell
      // gutter on either side.
      final pad = 2 * footprint.width / miningGridCellSize;
      final bound = footprint.deflate(pad).inflate(footprint.width);
      expect(
        hp.left >= bound.left - .01 &&
            hp.right <= bound.right + .01 &&
            hp.top >= bound.top - .01 &&
            hp.bottom <= bound.bottom + .01,
        isTrue,
        reason:
            'intermediate-pocket HP $hp leaves the capped one-cell bound '
            '$bound at offset 462 — the right-of-marker candidate must '
            'stay inside [spanLeft, spanRight) (spanLeft 140.83, so the '
            'pre-cap x=109-130.67 winner must never return)',
      );
    },
  );

  testWidgets(
    'keeps the intermediate-pocket HP marker-clear at 280x480 zero insets '
    'offset 462 and keeps offset 422 clear',
    (tester) async {
      // Measured geometry at offset 462 (dry 7-20-1, rig (7,21), discs
      // y 141-171, fixed-chrome band y 134-177 from viewportInsets
      // EdgeInsets(58, 134, 96, 303)):
      // - preferred full-width block x 164.17-185.83 crosses the seams
      //   disc x 183-213; every vertical-slide top keeps that x overlap;
      // - the inside strip left of the seams marker is 18px wide, above
      //   the scaled 30 * (280/672) = 12.5px narrowing floor, so the
      //   last-fallback strip keeps the preferred Y, narrows to
      //   x 164.17-182.17 and clears both discs and the row-21 rig;
      // - row 19 (y 115-139) tops all sit under the 134 fixed-chrome
      //   clearance and row 21 (y 162-185) cannot clear both the discs
      //   and the 177 boundary, so the strip is the only marker-clear
      //   placement.
      // At the nearby clear offset 422 the same dry state places the block
      // fully visible, marker-clear and inside the padded footprint.
      const rigCell = MiningGridCell(7, 21);
      final state = _stateWith(
        landing: _progress(
          commissioned: true,
          mines: _midPocketMines(dry: true),
          rigs: const [MiningRigPlacement(tier: RigTier.t1, cell: rigCell)],
        ),
      );
      final view = _siteView(state);
      swallowOnlyFleetDockOverflows();
      await _pumpMineSite(
        tester,
        size: const Size(280, 480),
        textScale: 1.0,
        freshMount: true,
        view: view,
        dock: _dockView(state),
      );
      const suffix = '7-20-1';
      final deposit = view.deposits.firstWhere(
        (candidate) => candidate.definition == _midPocket,
      );
      List<Rect> discs() => [
        for (final band in MiningBand.values)
          tester.getRect(find.byKey(Key('mining-depth-disc-${band.name}'))),
      ];
      Future<Rect> hpAt(double offset) async {
        _scrollPosition(tester).jumpTo(offset);
        await tester.pump();
        return tester.getRect(find.byKey(Key('mining-deposit-hp-$suffix')));
      }

      final mapRect = tester.getRect(find.byType(MiningGridMap));
      final hp = await hpAt(462);
      final seamsDisc = discs()[MiningBand.seams.index];
      final surface = tester.getRect(
        find.byKey(const Key('mining-grid-surface')),
      );
      final scale = surface.width / miningGridSceneWidth;
      final footprint = tester.getRect(
        find.byKey(
          Key(
            'mining-deposit-${_midPocket.x}-'
            '${_midPocket.y}-${_midPocket.size}',
          ),
        ),
      );
      final pad = 2 * footprint.width / miningGridCellSize;
      final paddedFootprint = footprint.deflate(pad);
      expect(
        hp.overlaps(seamsDisc),
        isFalse,
        reason:
            'dry intermediate-pocket HP $hp must clear the seams disc '
            '$seamsDisc at offset 462 by using the scaled-width inside '
            'strip',
      );
      for (final disc in discs()) {
        expect(
          hp.overlaps(disc),
          isFalse,
          reason:
              'dry intermediate-pocket HP $hp overlaps painted marker '
              '$disc at offset 462',
        );
      }
      expect(
        hp.right,
        lessThanOrEqualTo(seamsDisc.left - 2 * scale + .01),
        reason:
            'the inside strip must keep the 2 * scale gap left of the '
            'seams disc: HP $hp, disc $seamsDisc',
      );
      final rigRect = Rect.fromLTWH(
        surface.left + rigCell.x * miningGridCellSize * scale,
        surface.top + rigCell.y * miningGridCellSize * scale,
        miningGridCellSize * scale,
        miningGridCellSize * scale,
      );
      expect(
        hp.overlaps(rigRect),
        isFalse,
        reason:
            'dry intermediate-pocket HP $hp overlaps the row-21 rig '
            '$rigRect at offset 462',
      );
      expect(
        hp.left >= paddedFootprint.left - .01 &&
            hp.right <= paddedFootprint.right + .01 &&
            hp.top >= paddedFootprint.top - .01 &&
            hp.bottom <= paddedFootprint.bottom + .01,
        isTrue,
        reason:
            'dry intermediate-pocket HP $hp must stay inside its padded '
            'footprint $paddedFootprint at offset 462',
      );
      expect(
        hp.width,
        greaterThanOrEqualTo(30 * scale - .01),
        reason:
            'the inside strip must honour the scaled 30px floor '
            '(${30 * scale}px): HP width ${hp.width}',
      );
      expect(
        _hpSafePlacementExists(
          tester,
          view: view,
          mapRect: mapRect,
          viewportInsets: tester
              .widget<MiningGridMap>(find.byType(MiningGridMap))
              .viewportInsets,
          slotRect: tester.getRect(
            find.byKey(Key('mining-deposit-slots-$suffix')),
          ),
          discs: discs(),
          deposit: deposit,
        ),
        isTrue,
        reason:
            'the scaled-width inside strip is a safe marker-clear '
            'placement at offset 462 (dry 7-20-1)',
      );
      // The nearby clear viewing offset: fully visible, marker-clear,
      // inside the padded footprint.
      const clearOffset = 422.0;
      final clearHp = await hpAt(clearOffset);
      final clearFootprint = tester.getRect(
        find.byKey(
          Key(
            'mining-deposit-${_midPocket.x}-'
            '${_midPocket.y}-${_midPocket.size}',
          ),
        ),
      );
      final clearPadded = clearFootprint.deflate(
        2 * clearFootprint.width / miningGridCellSize,
      );
      expect(
        clearHp.left >= clearPadded.left - .01 &&
            clearHp.right <= clearPadded.right + .01 &&
            clearHp.top >= clearPadded.top - .01 &&
            clearHp.bottom <= clearPadded.bottom + .01,
        isTrue,
        reason:
            'dry intermediate-pocket HP $clearHp must sit inside its '
            'padded footprint $clearPadded at the clear offset '
            '$clearOffset',
      );
      for (final disc in discs()) {
        expect(
          clearHp.overlaps(disc),
          isFalse,
          reason:
              'dry intermediate-pocket HP $clearHp overlaps painted '
              'marker $disc at the clear offset $clearOffset',
        );
      }
      expect(
        mapRect.contains(clearHp.topLeft) &&
            mapRect.contains(clearHp.bottomRight),
        isTrue,
        reason:
            'dry intermediate-pocket HP $clearHp must be fully visible '
            'at the clear offset $clearOffset',
      );
    },
  );

  testWidgets(
    'uses the scaled-width strip right of the marker for pocket 9-20 at '
    '280x480 zero insets offset 462',
    (tester) async {
      // Measured geometry at offset 462 (dry 9-20-1, rig (9,21)): the
      // padded pocket spans x 210.83-232.50 and the seams disc spans
      // x 183-213, so no left strip exists; x 213.83-232.50 is a
      // marker-clear 18.67px strip above the scaled 12.5px floor. Rows 19
      // and 21 are blocked by the fixed chrome boundary, discs and rig, so
      // this strip is the only marker-clear placement.
      final pocket = _landingDefinition.deposits.firstWhere(
        (deposit) => deposit.size == 1 && deposit.x == 9,
      );
      final pocketIndex = _landingDefinition.deposits.indexOf(pocket);
      const rigCell = MiningGridCell(9, 21);
      expect(
        uniqueAdjacentDeposit(
          deposits: _landingDefinition.deposits,
          cell: rigCell,
        ),
        pocket,
        reason: 'the rig must sit beside pocket 9-20 itself',
      );
      final state = _stateWith(
        landing: _progress(
          commissioned: true,
          mines: _edgePocketMines(pocketIndex, dry: true),
          rigs: const [MiningRigPlacement(tier: RigTier.t1, cell: rigCell)],
        ),
      );
      final view = _siteView(state);
      swallowOnlyFleetDockOverflows();
      await _pumpMineSite(
        tester,
        size: const Size(280, 480),
        textScale: 1.0,
        freshMount: true,
        view: view,
        dock: _dockView(state),
      );
      _scrollPosition(tester).jumpTo(462);
      await tester.pump();

      const suffix = '9-20-1';
      final hp = tester.getRect(find.byKey(Key('mining-deposit-hp-$suffix')));
      final discs = [
        for (final band in MiningBand.values)
          tester.getRect(find.byKey(Key('mining-depth-disc-${band.name}'))),
      ];
      final seamsDisc = discs[MiningBand.seams.index];
      final surface = tester.getRect(
        find.byKey(const Key('mining-grid-surface')),
      );
      final scale = surface.width / miningGridSceneWidth;
      final footprint = tester.getRect(
        find.byKey(Key('mining-deposit-${pocket.x}-${pocket.y}-1')),
      );
      final paddedFootprint = footprint.deflate(
        2 * footprint.width / miningGridCellSize,
      );
      final rightStripLeft = seamsDisc.right + 2 * scale;
      expect(
        seamsDisc.left - 2 * scale - paddedFootprint.left,
        lessThan(30 * scale),
        reason:
            'the fixture must leave no usable left strip: padded footprint '
            '$paddedFootprint, seams disc $seamsDisc',
      );
      expect(
        paddedFootprint.right - rightStripLeft,
        greaterThanOrEqualTo(30 * scale),
        reason:
            'the fixture must leave a usable right strip above the scaled '
            'floor (${30 * scale}px): padded footprint $paddedFootprint, '
            'seams disc $seamsDisc',
      );
      for (final disc in discs) {
        expect(
          hp.overlaps(disc),
          isFalse,
          reason:
              'dry pocket 9-20 HP $hp overlaps painted marker $disc at '
              'offset 462',
        );
      }
      expect(
        hp.left,
        greaterThanOrEqualTo(rightStripLeft - .01),
        reason:
            'the right strip must keep the 2 * scale gap right of the '
            'seams disc: HP $hp, disc $seamsDisc',
      );
      final rigRect = Rect.fromLTWH(
        surface.left + rigCell.x * miningGridCellSize * scale,
        surface.top + rigCell.y * miningGridCellSize * scale,
        miningGridCellSize * scale,
        miningGridCellSize * scale,
      );
      expect(
        hp.overlaps(rigRect),
        isFalse,
        reason: 'dry pocket 9-20 HP $hp overlaps the row-21 rig $rigRect',
      );
      expect(
        hp.left >= paddedFootprint.left - .01 &&
            hp.right <= paddedFootprint.right + .01 &&
            hp.top >= paddedFootprint.top - .01 &&
            hp.bottom <= paddedFootprint.bottom + .01,
        isTrue,
        reason:
            'dry pocket 9-20 HP $hp must stay inside its padded footprint '
            '$paddedFootprint at offset 462',
      );
      expect(
        hp.width,
        greaterThanOrEqualTo(30 * scale - .01),
        reason:
            'the right strip must honour the scaled 30px floor '
            '(${30 * scale}px): HP width ${hp.width}',
      );
      expect(
        _hpSafePlacementExists(
          tester,
          view: view,
          mapRect: tester.getRect(find.byType(MiningGridMap)),
          viewportInsets: tester
              .widget<MiningGridMap>(find.byType(MiningGridMap))
              .viewportInsets,
          slotRect: tester.getRect(
            find.byKey(Key('mining-deposit-slots-$suffix')),
          ),
          discs: discs,
          deposit: view.deposits.firstWhere(
            (candidate) => candidate.definition == pocket,
          ),
        ),
        isTrue,
        reason:
            'the scaled-width strip right of the marker is a safe '
            'marker-clear placement at offset 462 (dry 9-20-1)',
      );
    },
  );

  testWidgets(
    'keeps the leftmost pocket HP block uncollapsed at 778x402 zero insets '
    'where the pocket top aligns with the compact strip top',
    (tester) async {
      // Breakage b reproduction attempt (sliver candidates), the
      // reviewer's exact reachable configuration: 778x402, ZERO insets,
      // dry (0,20) with ONE legal rig on (0,19), production content,
      // scrolled until the pocket's top equals the compact strip's top.
      // Measured: the compact strip IS the rail form here — rail
      // Rect.fromLTRB(0, 236, 200, 280), a 200x44 horizontal row far from
      // the right-edge column, with painted discs y 243-273 — and the
      // alignment offset is 1010 (footprint top 236 == strip top 236; the
      // 674dp cavern centres the 672-scene-px grid at x=1). At that
      // offset the block places marker-clear in row 19 right of the rig:
      // Rect.fromLTRB(57, 211.4, 109, 231.1) — the obstruction-side span
      // (57..111) is 54 scene px wide, far above the 30-scene-px
      // narrowing floor, so no sliver candidate is even offered and the
      // reachable defect does not reproduce on the real screen.
      // Characterization test, labelled as such: it pins the rendered
      // contract at the reviewer's viewport — the narrowing floor, an
      // uncollapsed painted text rect and the capped padded-footprint
      // plus one-cell bound — at every reachable offset.
      const rigCell = MiningGridCell(0, 19);
      final state = _stateWith(
        landing: _progress(
          commissioned: true,
          mines: _edgePocketMines(_leftPocketIndex, dry: true),
          rigs: const [MiningRigPlacement(tier: RigTier.t1, cell: rigCell)],
        ),
      );
      expect(
        uniqueAdjacentDeposit(
          deposits: _landingDefinition.deposits,
          cell: rigCell,
        ),
        _leftPocket,
        reason: "the rig must occupy the leftmost pocket's legal perimeter",
      );
      await _pumpMineSite(
        tester,
        size: const Size(778, 402),
        textScale: 1.0,
        freshMount: true,
        view: _siteView(state),
        dock: _dockView(state),
      );
      final position = _scrollPosition(tester);
      final surface = tester.getRect(
        find.byKey(const Key('mining-grid-surface')),
      );
      final scale = surface.width / miningGridSceneWidth;
      final floor = 30 * scale;
      const suffix = '0-20-1';
      // Establish the rail form: the compact strip is a horizontal row
      // parked left, not the right-edge column.
      final rail = tester.getRect(find.byKey(const Key('mining-depth-rail')));
      expect(
        rail.width,
        greaterThan(rail.height),
        reason:
            'the rail must be the compact horizontal strip row at '
            '778x402 zero insets for the reviewer configuration to be '
            'reachable (measured rail $rail)',
      );
      expect(
        rail.right,
        lessThan(surface.width / 2),
        reason:
            'the compact strip must park left of the scene, far from '
            'the right-edge column (measured rail $rail)',
      );
      // Scroll until the pocket's top equals the compact strip's top.
      position.jumpTo(0);
      await tester.pump();
      final footprintAtZero = tester.getRect(
        find.byKey(
          Key(
            'mining-deposit-${_leftPocket.x}-'
            '${_leftPocket.y}-${_leftPocket.size}',
          ),
        ),
      );
      final alignedOffset = footprintAtZero.top - rail.top;
      expect(
        alignedOffset,
        greaterThanOrEqualTo(0),
        reason: 'alignment offset must be reachable',
      );
      position.jumpTo(alignedOffset);
      await tester.pump();
      final footprint = tester.getRect(
        find.byKey(
          Key(
            'mining-deposit-${_leftPocket.x}-'
            '${_leftPocket.y}-${_leftPocket.size}',
          ),
        ),
      );
      expect(
        (footprint.top - rail.top).abs(),
        lessThanOrEqualTo(.5),
        reason:
            'offset $alignedOffset must align the pocket top with the '
            'compact strip top',
      );
      void expectRenderedContract(double offset) {
        final hp = tester.getRect(find.byKey(Key('mining-deposit-hp-$suffix')));
        expect(
          hp.width,
          greaterThanOrEqualTo(floor),
          reason:
              'leftmost-pocket HP block $hp collapsed below the '
              '${floor.toStringAsFixed(1)}px narrowing floor at offset '
              '$offset — a sliver obstruction-side candidate won the row '
              'search; the FittedBox would letterbox the HP/countdown text '
              'into that width',
        );
        final foot = tester.getRect(
          find.byKey(
            Key(
              'mining-deposit-${_leftPocket.x}-'
              '${_leftPocket.y}-${_leftPocket.size}',
            ),
          ),
        );
        final pad = 2 * foot.width / miningGridCellSize;
        final bound = foot.deflate(pad).inflate(foot.width);
        expect(
          hp.left >= bound.left - .01 &&
              hp.right <= bound.right + .01 &&
              hp.top >= bound.top - .01 &&
              hp.bottom <= bound.bottom + .01,
          isTrue,
          reason:
              'leftmost-pocket HP $hp leaves the capped one-cell bound '
              '$bound at offset $offset',
        );
        for (final element
            in find
                .descendant(
                  of: find.byKey(Key('mining-deposit-hp-$suffix')),
                  matching: find.byType(Text),
                )
                .evaluate()) {
          final textRect = tester.getRect(find.byWidget(element.widget));
          expect(
            textRect.width,
            greaterThanOrEqualTo(hp.width / 2),
            reason:
                'leftmost-pocket painted text $textRect collapsed inside '
                'its ${hp.width.toStringAsFixed(1)}px block at offset '
                '$offset — the FittedBox letterboxed the HP/countdown text',
          );
        }
      }

      expectRenderedContract(alignedOffset);
      for (var offset = 0.0; offset <= position.maxScrollExtent; offset += 12) {
        position.jumpTo(offset);
        await tester.pump();
        expectRenderedContract(offset);
      }
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('no authored viewport leaves the rightmost pocket a blocked rail '
      'crossing at any scroll offset', (tester) async {
    // Case B verdict for the brief's one allowed exception: with the
    // strictly valid commissioned open-Motherlode save, the working and
    // dry rightmost pocket, and the legal unique neighbour occupied at
    // (11,21) and at (11,19), production's fallbacks keep the
    // HP/countdown block clear of every painted disc at every reachable
    // offset on every authored viewport — including the reference
    // landscape 874x402 with safe area, where the compact rail strip's
    // discs sit horizontally left of the rightmost pocket (pinned gap
    // below), so the vertical approach can never produce an overlap. Any
    // overlap this sweep meets is judged by the brief's exact gated rule —
    // tolerated only for 11-20-1 and only when [_hpSafePlacementExists]
    // finds no marker-clear placement left (real viewport insets) — and
    // [_expectSlotLabelsSafe] applies the same gate to every deposit, so
    // an avoidable regression fails immediately. The forced-crossing test
    // below drives the exception's geometry itself.
    const configs = [
      (Size(390, 730), EdgeInsets.zero),
      (Size(390, 680), EdgeInsets.zero),
      (Size(360, 640), EdgeInsets.zero),
      (Size(360, 640), EdgeInsets.only(top: 24, bottom: 48)),
      (Size(390, 844), EdgeInsets.only(top: 47, bottom: 34)),
      (Size(874, 402), EdgeInsets.only(left: 47, right: 47)),
    ];
    for (final dry in const [false, true]) {
      for (final rigCell in const [
        MiningGridCell(11, 21),
        MiningGridCell(11, 19),
      ]) {
        final state = _stateWith(
          landing: _progress(
            commissioned: true,
            mines: _rightPocketMines(dry: dry),
            rigs: [MiningRigPlacement(tier: RigTier.t1, cell: rigCell)],
          ),
        );
        final view = _siteView(state);
        final hpSuffix =
            '${_rightPocket.x}-${_rightPocket.y}-${_rightPocket.size}';
        final hpKey = Key('mining-deposit-hp-$hpSuffix');
        for (final (size, padding) in configs) {
          await _pumpMineSite(
            tester,
            size: size,
            padding: padding,
            textScale: 1.0,
            freshMount: true,
            view: view,
            dock: _dockView(state),
          );
          final position = _scrollPosition(tester);
          // The discs are a fixed Positioned overlay: they never move with
          // scroll, while the pocket's HP zone (free row 19 .. below-footprint
          // row 21) has viewport y = surfaceTopAt(0) + row * cell - offset,
          // strictly decreasing in offset. So max scroll is the unique
          // binding frame for every "zone reaches the discs" event, and the
          // zone meets a disc's vertical span only inside
          // [surfaceTop + 19c - disc.bottom - margin,
          //  surfaceTop + 21c - disc.top + margin]
          // (margin = the taller dry HP block). Sample the whole range
          // coarsely, then those exact windows at 1px. Every sampled offset
          // checks the real rendered HP and slot rectangles, so the sweep
          // covers the actual placement at 1px resolution across the whole
          // disc-approach range; it is sampled coverage, not a continuous
          // proof over [0, maxScrollExtent] — the selected fallback can move
          // discontinuously between adjacent offsets, and the endpoint
          // bounds below cover the max-scroll binding frame.
          position.jumpTo(0);
          await tester.pump();
          final surface = tester.getRect(
            find.byKey(const Key('mining-grid-surface')),
          );
          final surfaceTop = surface.top;
          final cell = surface.width / MiningContentRegistry.mineGridWidth;
          final maxScroll = position.maxScrollExtent;
          final discs = [
            for (final band in MiningBand.values)
              tester.getRect(find.byKey(Key('mining-depth-disc-${band.name}'))),
          ];
          const line = 8.0 * 1.1;
          final approachMargin =
              (line + 2 + 3 + line) * (cell / miningGridCellSize);
          final sampleOffsets = <double>{
            0.0,
            maxScroll,
            for (var offset = 0.0; offset <= maxScroll; offset += 12) offset,
          };
          for (final disc in discs) {
            final start =
                (surfaceTop + 19 * cell - disc.bottom - approachMargin)
                    .clamp(0.0, maxScroll)
                    .ceilToDouble();
            final end = (surfaceTop + 21 * cell - disc.top + approachMargin)
                .clamp(0.0, maxScroll)
                .floorToDouble();
            for (var offset = start; offset <= end; offset += 1) {
              sampleOffsets.add(offset);
            }
          }
          final offsets = sampleOffsets.toList()..sort();
          for (final offset in offsets) {
            position.jumpTo(offset);
            await tester.pump();
            final hp = tester.getRect(find.byKey(hpKey));
            final slotRect = tester.getRect(
              find.byKey(Key('mining-deposit-slots-$hpSuffix')),
            );
            // The slot label is the second clearance partner production's
            // HP search must satisfy alongside the painted discs; verify
            // the actual rectangles explicitly at every sampled offset.
            expect(
              hp.overlaps(slotRect),
              isFalse,
              reason:
                  'rightmost-pocket HP $hp overlaps its slot label $slotRect '
                  'at offset $offset of $size (${dry ? 'dry' : 'working'}, '
                  'rig $rigCell)',
            );
            final crossings = discs.where(hp.overlaps).toList();
            if (crossings.isNotEmpty) {
              // The brief's exact gated rule: only 11-20-1 may cross, and
              // only while no safe marker-clear placement exists.
              final safePlacement = _hpSafePlacementExists(
                tester,
                view: view,
                mapRect: tester.getRect(find.byType(MiningGridMap)),
                viewportInsets: tester
                    .widget<MiningGridMap>(find.byType(MiningGridMap))
                    .viewportInsets,
                slotRect: tester.getRect(
                  find.byKey(Key('mining-deposit-slots-$hpSuffix')),
                ),
                discs: discs,
                deposit: view.deposits.firstWhere(
                  (candidate) => candidate.definition == _rightPocket,
                ),
              );
              expect(
                safePlacement,
                isFalse,
                reason:
                    'rightmost-pocket HP $hp overlaps painted markers '
                    '$crossings at offset $offset of $size '
                    '(${dry ? 'dry' : 'working'}, rig $rigCell) while a '
                    'safe marker-clear placement exists — avoidable '
                    'crossing',
              );
            }
            // Landscape 874x402: the depth rail is the compact strip
            // below the scene's visible bottom, so the binding bound is
            // horizontal, not vertical — pin the measured gap between
            // every disc's right edge and the pocket footprint's left
            // edge. The HP block and slot label never leave the footprint
            // band (all in-footprint candidates plus the capped one-cell
            // gutter shift stay within one 56dp cell of it), so no
            // vertical approach can produce an overlap at any offset.
            if (size.width > size.height) {
              final pocketRect = tester.getRect(
                find.byKey(Key('mining-deposit-chrome-$hpSuffix')),
              );
              for (final disc in discs) {
                expect(
                  pocketRect.left,
                  greaterThan(disc.right),
                  reason:
                      'landscape $size pocket footprint $pocketRect '
                      '(pocketRect.right ${pocketRect.right}, railDisc.left '
                      '${disc.left}) must sit horizontally right of every '
                      'rail disc $disc at offset $offset — the compact '
                      'strip parks below the scene left of the pocket, so '
                      'no HP candidate or slot label can meet a disc',
                );
              }
            }
            _expectSlotLabelsSafe(
              tester,
              view: view,
              size: size,
              content: _content,
              allowHitOverlap: true,
            );
          }
          // Footprint-bound endpoint coverage at the binding frame: the
          // footprint itself translates rigidly (y(s) = y(0) - s, strictly
          // decreasing), so max scroll bounds every footprint-tied quantity
          // below. The selected slot/HP rectangles are whatever fallback the
          // placement search picks at each offset and can change
          // discontinuously between adjacent offsets; their per-offset
          // coverage is the 1px sweep above, and the max-scroll assertions
          // here bind the placement chosen at that endpoint.
          position.jumpTo(maxScroll);
          await tester.pump();
          final pocketAtMax = tester.getRect(
            find.byKey(Key('mining-deposit-chrome-$hpSuffix')),
          );
          final slotAtMax = tester.getRect(
            find.byKey(Key('mining-deposit-slots-$hpSuffix')),
          );
          final hpAtMax = tester.getRect(find.byKey(hpKey));
          final maxDiscRight = discs.map((disc) => disc.right).reduce(math.max);
          final maxDiscBottom = discs
              .map((disc) => disc.bottom)
              .reduce(math.max);
          // Monotonicity anchor: at offset 0 the footprint top sits
          // strictly lower on screen than at max scroll
          // (y(0) = y@max + maxScrollExtent), the y(s) = y(0) - s decrease
          // every bound below relies on.
          position.jumpTo(0);
          await tester.pump();
          final pocketAtZero = tester.getRect(
            find.byKey(Key('mining-deposit-chrome-$hpSuffix')),
          );
          expect(
            pocketAtZero.top,
            greaterThan(pocketAtMax.top),
            reason:
                '$size (${dry ? 'dry' : 'working'}, rig $rigCell): pocket '
                'footprint top must strictly decrease with scroll (offset 0 '
                '${pocketAtZero.top} vs max scroll ${pocketAtMax.top}) for '
                'the continuous bound over [0, $maxScroll] to hold',
          );
          position.jumpTo(maxScroll);
          await tester.pump();
          if (pocketAtMax.left > maxDiscRight) {
            // Horizontally disjoint viewport (360x640 safe 24/48,
            // 874x402 safe 47/47): the footprint band — and every
            // in-footprint HP/slot candidate, whose x never leaves the
            // footprint band — sits strictly right of every painted disc,
            // and horizontal positions are scroll-invariant, so zero
            // disc-overlap geometry exists for any candidate that stays
            // inside the footprint. The in-footprint slot top vs
            // bottom-aligned HP bottom separation is asserted here at
            // the binding frame; per-offset selection is the sweep's job
            // above, since the fallback can change discontinuously.
            expect(
              pocketAtMax.left,
              greaterThan(maxDiscRight),
              reason:
                  '$size (${dry ? 'dry' : 'working'}, rig $rigCell): pocket '
                  'footprint $pocketAtMax must sit horizontally right of '
                  'every rail disc (max right $maxDiscRight) at max scroll '
                  '— scroll-invariant, so zero disc overlap at every real '
                  'offset s in [0, $maxScroll]',
            );
            expect(
              hpAtMax.top - slotAtMax.bottom,
              greaterThan(0),
              reason:
                  '$size (${dry ? 'dry' : 'working'}, rig $rigCell): HP top '
                  '${hpAtMax.top} must sit strictly below the slot label '
                  'bottom ${slotAtMax.bottom} at max scroll — the sweep '
                  'above checks the actual placement at every sampled '
                  'offset; this pins the binding frame',
            );
          } else {
            // Right-column portrait viewport (390x730, 390x680, 360x640
            // zero, 390x844 safe): the disc band crosses the footprint
            // horizontally, so the bound is vertical. While the same
            // top-right slot candidate and bottom-aligned HP candidate stay
            // selected, their scroll-tied y translates rigidly
            // (y(s) = y@max + (maxScrollExtent - s) >= y@max) and their x is
            // scroll-invariant, so the endpoint bounds below hold at every
            // such offset; the 1px sweep above covers the actual selection
            // whenever the fallback changes discontinuously.
            expect(
              slotAtMax.left,
              greaterThan(maxDiscRight),
              reason:
                  '$size (${dry ? 'dry' : 'working'}, rig $rigCell): slot '
                  'label $slotAtMax must sit horizontally right of every '
                  'rail disc (max right $maxDiscRight) at max scroll — its '
                  'x is scroll-invariant for the selected candidate; the '
                  'sweep above covers fallback switches',
            );
            expect(
              hpAtMax.top,
              greaterThan(maxDiscBottom),
              reason:
                  '$size (${dry ? 'dry' : 'working'}, rig $rigCell): HP top '
                  '${hpAtMax.top} at max scroll must sit strictly below '
                  'every painted disc (max bottom $maxDiscBottom) — while '
                  'this candidate stays selected, hp.top(s) >= hp.top@max '
                  'keeps the clearance; the sweep above covers fallback '
                  'switches',
            );
            expect(
              hpAtMax.top,
              greaterThan(slotAtMax.bottom),
              reason:
                  '$size (${dry ? 'dry' : 'working'}, rig $rigCell): HP top '
                  '${hpAtMax.top} at max scroll must sit strictly below the '
                  'slot label bottom ${slotAtMax.bottom} — the sweep above '
                  'checks the actual placement at every sampled offset; '
                  'this pins the binding frame',
            );
          }
          expect(tester.takeException(), isNull);
        }
      }
    }
  });

  testWidgets(
    'slides the rightmost-pocket HP block marker-clear beside the perimeter '
    'rig when the discs park over the pocket zone, and keeps it in-footprint '
    'clear at the raised rail',
    (tester) async {
      // The corrected bounded search on a strictly valid save in working
      // AND dry/refilling states: ONE legal rig on the 1-slot pocket's
      // unique perimeter cell (11,21), openMotherlodeHistory with only
      // deposit 5 customized. The production vertical rail column — four
      // 30dp painted discs at the real 36.875dp target spacing — is parked
      // (railTop 550 at 390x730) so its lower discs cover BOTH the free row
      // 19 above the pocket and the row-20 footprint in column 11's disc
      // band (x 345-375). Preferred corners, the narrowed strip, the capped
      // gutter shift and every vertical-slide candidate overlap a painted
      // disc (the 6.9dp gaps are narrower than the HP block), so the block
      // must leave the footprint: the completed free-row fallback slides it
      // into the capped-gutter sub-span left of the rig below the pocket,
      // strictly marker-clear — the crossing exception stays reserved for
      // geometries where genuinely no safe placement exists. Raising the
      // rail (railTop 420) shifts every disc clear of the pocket zone and
      // the identical state places the block marker-clear inside the
      // footprint — proving the safe branch of [_hpSafePlacementExists]
      // against real production layout, working and dry. What this test
      // does NOT prove: the exception's other half. The negative gate —
      // safePlacement false with the crossing permitted — is covered by
      // the ruled leftmost-pocket offset-448 characterization below
      // ('rules the leftmost-pocket compact-strip crossing...') in both
      // states: the dry block at 448 has no safe placement (the crossing
      // is permitted only under that guard) while the working block does
      // and stays marker-clear. This
      // test also pins the capped geometry its placement claims: the
      // rendered block must lie inside the padded footprint inflated by
      // at most the one-cell gutter — the sub-span beside the rig the
      // free-row fallback selects — asserted below for both states.
      Future<void> pumpForced(
        MineSiteView view, {
        required double railTop,
      }) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(390, 730);
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });
        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(
              brightness: Brightness.dark,
              fontFamily: 'Orbitron',
            ),
            builder: (context, child) =>
                Material(type: MaterialType.transparency, child: child!),
            home: MediaQuery.withClampedTextScaling(
              minScaleFactor: 1,
              maxScaleFactor: 1,
              child: MiningGridMap(
                view: view,
                onCellTap: (_) {},
                impactSequence: 0,
                reducedMotion: true,
                railTop: railTop,
              ),
            ),
          ),
        );
        await tester.pump();
      }

      MineSiteView viewWith(
        List<MiningRigPlacement> rigs, {
        required bool dry,
      }) {
        final state = _stateWith(
          landing: _progress(
            commissioned: true,
            mines: _rightPocketMines(dry: dry),
            rigs: rigs,
          ),
        );
        return _siteView(state);
      }

      Rect depositFootprint(MiningDepositDefinition deposit) {
        final surface = tester.getRect(
          find.byKey(const Key('mining-grid-surface')),
        );
        final cell = surface.width / MiningContentRegistry.mineGridWidth;
        return Rect.fromLTWH(
          surface.left + deposit.x * cell,
          surface.top + deposit.y * cell,
          deposit.size * cell,
          deposit.size * cell,
        );
      }

      Rect pocketFootprint() => depositFootprint(_rightPocket);

      final neighborPocket = _landingDefinition.deposits.firstWhere(
        (deposit) => deposit.size == 1 && deposit.x == 9 && deposit.y == 20,
      );
      const legalRigCell = MiningGridCell(11, 21);

      Rect rigFootprint() {
        final surface = tester.getRect(
          find.byKey(const Key('mining-grid-surface')),
        );
        final cell = surface.width / MiningContentRegistry.mineGridWidth;
        return Rect.fromLTWH(
          surface.left + legalRigCell.x * cell,
          surface.top + legalRigCell.y * cell,
          cell,
          cell,
        );
      }

      Rect slotRect() =>
          tester.getRect(find.byKey(const Key('mining-deposit-slots-11-20-1')));

      List<Rect> discs() => [
        for (final band in MiningBand.values)
          tester.getRect(find.byKey(Key('mining-depth-disc-${band.name}'))),
      ];

      bool safePlacement(MineSiteView view) => _hpSafePlacementExists(
        tester,
        view: view,
        mapRect: tester.getRect(find.byType(MiningGridMap)),
        viewportInsets: tester
            .widget<MiningGridMap>(find.byType(MiningGridMap))
            .viewportInsets,
        slotRect: slotRect(),
        discs: discs(),
        deposit: view.deposits.firstWhere(
          (candidate) => candidate.definition == _rightPocket,
        ),
      );

      const blockedRailTop = 550.0;
      const clearRailTop = 420.0;
      for (final dry in const [false, true]) {
        final phase = dry ? 'dry/refilling' : 'working';
        final view = viewWith([
          MiningRigPlacement(tier: RigTier.t1, cell: legalRigCell),
        ], dry: dry);
        expect(
          uniqueAdjacentDeposit(
            deposits: _landingDefinition.deposits,
            cell: legalRigCell,
          ),
          _rightPocket,
          reason:
              'the blocking rig must sit on a legal unique perimeter '
              'cell of the rightmost pocket itself',
        );

        await pumpForced(view, railTop: blockedRailTop);
        final pocket = pocketFootprint();
        final row19 = pocket.shift(Offset(0, -pocket.height));
        final blockedDiscs = discs();
        expect(
          blockedDiscs.every(
            (disc) => disc.right > pocket.left && disc.left < pocket.right,
          ),
          isTrue,
          reason:
              'the vertical rail column must park its discs across column '
              "11's disc band over the rightmost pocket",
        );
        expect(
          blockedDiscs[MiningBand.seams.index].overlaps(row19),
          isTrue,
          reason: 'a painted disc must cover the free row 19 above the pocket',
        );
        expect(
          blockedDiscs[MiningBand.lodes.index].overlaps(row19),
          isTrue,
          reason: 'a painted disc must cover the free row 19 above the pocket',
        );
        expect(
          blockedDiscs[MiningBand.seams.index].overlaps(pocket),
          isTrue,
          reason: 'a painted disc must cover the pocket footprint',
        );
        expect(
          blockedDiscs[MiningBand.pockets.index].overlaps(pocket),
          isTrue,
          reason: 'a painted disc must cover the footprint lower part',
        );
        final blockedHp = tester.getRect(
          find.byKey(const Key('mining-deposit-hp-11-20-1')),
        );
        expect(
          blockedDiscs.any(blockedHp.overlaps),
          isFalse,
          reason:
              'the completed free-row fallback slides the block into the '
              'capped-gutter sub-span beside the rig below the pocket, so '
              'the parked discs stay clear of the HP/countdown in the '
              '$phase state',
        );
        expect(
          safePlacement(view),
          isTrue,
          reason:
              'the row-slide placement is a safe marker-clear placement '
              'the gate must find ($phase)',
        );
        // The rendered block occupies exactly the capped sub-span the
        // fallback claims: inside the padded footprint inflated by at
        // most the one-cell gutter on either side.
        final pocketRect = pocketFootprint();
        final cappedBound = pocketRect
            .deflate(2 * pocketRect.width / miningGridCellSize)
            .inflate(pocketRect.width);
        expect(
          blockedHp.left >= cappedBound.left - .01 &&
              blockedHp.right <= cappedBound.right + .01 &&
              blockedHp.top >= cappedBound.top - .01 &&
              blockedHp.bottom <= cappedBound.bottom + .01,
          isTrue,
          reason:
              'the gutter placement $blockedHp must sit inside the capped '
              'one-cell bound $cappedBound ($phase)',
        );
        expect(
          blockedHp.overlaps(slotRect()),
          isFalse,
          reason: 'the gutter placement keeps its slot label clear ($phase)',
        );
        expect(
          blockedHp.overlaps(depositFootprint(neighborPocket)),
          isFalse,
          reason:
              'the gutter placement keeps the neighbouring pocket '
              '(9,20) clear ($phase)',
        );
        expect(
          blockedHp.overlaps(rigFootprint()),
          isFalse,
          reason:
              'the gutter placement keeps the occupied legal rig '
              '(11,21) clear ($phase)',
        );
        final blockedMap = tester.getRect(find.byType(MiningGridMap));
        expect(
          blockedMap.contains(blockedHp.topLeft) &&
              blockedMap.contains(blockedHp.bottomRight),
          isTrue,
          reason: 'the gutter placement stays fully visible ($phase)',
        );

        // Discs shifted clear of the pocket zone: the identical state now
        // has a marker-clear placement and production keeps the block
        // strictly clear of every painted marker, the slot, the neighbour
        // and the rig, fully visible.
        await pumpForced(view, railTop: clearRailTop);
        final clearDiscs = discs();
        expect(
          clearDiscs.any((disc) => disc.overlaps(pocket)),
          isFalse,
          reason:
              'the shifted rail parks every painted disc clear of the '
              'pocket footprint',
        );
        expect(
          safePlacement(view),
          isTrue,
          reason:
              'a safe marker-clear placement exists once the discs shift '
              'clear ($phase)',
        );
        final clearedHp = tester.getRect(
          find.byKey(const Key('mining-deposit-hp-11-20-1')),
        );
        for (final disc in clearDiscs) {
          expect(
            clearedHp.overlaps(disc),
            isFalse,
            reason:
                'HP/countdown $clearedHp stays strictly clear of painted '
                'marker $disc ($phase)',
          );
        }
        expect(
          clearedHp.overlaps(slotRect()),
          isFalse,
          reason: 'the clear placement keeps the slot label clear ($phase)',
        );
        expect(
          clearedHp.overlaps(depositFootprint(neighborPocket)),
          isFalse,
          reason:
              'the clear placement keeps the neighbouring pocket (9,20) '
              'clear ($phase)',
        );
        expect(
          clearedHp.overlaps(rigFootprint()),
          isFalse,
          reason:
              'the clear placement keeps the occupied legal rig (11,21) '
              'clear ($phase)',
        );
        final mapRect = tester.getRect(find.byType(MiningGridMap));
        expect(
          mapRect.contains(clearedHp.topLeft) &&
              mapRect.contains(clearedHp.bottomRight),
          isTrue,
          reason: 'HP/countdown fully visible ($phase)',
        );
      }
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'keeps the zero-inset 360x640 rail column off the bottom-right cell '
    'centre',
    (tester) async {
      // 360x640 at 1.3x text with no safe-area insets leaves a clear band
      // just tall enough for four 36dp targets, but the bottom-right legal
      // cell scrolls into its lower edge. The rail must reserve that row
      // instead of intercepting the cell's centre tap.
      final taps = <MiningGridCell>[];
      const bottomRight = MiningGridCell(11, 21);
      expect(
        deployableMiningCells(_landingDefinition, openBands: 2),
        contains(bottomRight),
        reason: 'the occupied bottom-right pocket perimeter cell must be legal',
      );
      final state = _stateWith(
        cash: 412,
        landing: _progress(
          mines: _seamsHistory,
          rigs: const [MiningRigPlacement(tier: RigTier.t1, cell: bottomRight)],
        ),
      );
      await _pumpMineSite(
        tester,
        size: const Size(360, 640),
        view: _siteView(state),
        dock: _dockView(state),
        onGridCellTap: taps.add,
      );

      final rail = tester.getRect(find.byKey(const Key('mining-depth-rail')));
      expect(rail.width, 44, reason: 'the rail is a right-edge column');
      expect(rail.right, 352);

      final position = _scrollPosition(tester);
      position.jumpTo(position.maxScrollExtent);
      await tester.pump();
      final center = _cellPoint(tester, bottomRight);
      expect(
        rail.contains(center),
        isFalse,
        reason: 'rail $rail centre $center',
      );
      // Only the bottom row is reserved: other right-column cells slide
      // clear of the column by scrolling (see the long-press reach tests).

      await tester.tapAt(center);
      await tester.pump();
      expect(taps, <MiningGridCell>[bottomRight]);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'keeps the zero-inset landscape rail off the bottom-right cell centre',
    (tester) async {
      // 590x360 with no safe-area insets is the narrow landscape case: the map
      // column still reaches the rail's right-edge column, but the bottom
      // scroll padding puts the last row's centre well above the rail band's
      // lower edge. The rail must stay above that row at maximum scroll.
      final taps = <MiningGridCell>[];
      const bottomRight = MiningGridCell(11, 21);
      expect(
        deployableMiningCells(_landingDefinition, openBands: 2),
        contains(bottomRight),
        reason: 'the occupied bottom-right pocket perimeter cell must be legal',
      );
      final state = _stateWith(
        cash: 412,
        landing: _progress(
          mines: _seamsHistory,
          rigs: const [MiningRigPlacement(tier: RigTier.t1, cell: bottomRight)],
        ),
      );
      await _pumpMineSite(
        tester,
        size: const Size(590, 360),
        view: _siteView(state),
        dock: _dockView(state),
        onGridCellTap: taps.add,
      );

      final rail = tester.getRect(find.byKey(const Key('mining-depth-rail')));
      final position = _scrollPosition(tester);
      position.jumpTo(position.maxScrollExtent);
      await tester.pump();
      final center = _cellPoint(tester, bottomRight);
      expect(
        rail.contains(center),
        isFalse,
        reason: 'rail $rail centre $center',
      );
      _expectRailClearOfLegalCellCentres(tester, const [bottomRight]);

      await tester.tapAt(center);
      await tester.pump();
      expect(taps, <MiningGridCell>[bottomRight]);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('keeps the compact portrait rail clear of Back', (tester) async {
    // 390x530 with a 47dp status bar and 34dp home indicator: the compact
    // row shares the upper chrome band, so its first target must not become
    // a Back tap.
    var backed = false;
    final state = _stateWith(landing: _progress());
    await _pumpMineSite(
      tester,
      size: const Size(390, 530),
      padding: const EdgeInsets.only(top: 47, bottom: 34),
      view: _siteView(state),
      dock: _dockView(state),
      onBack: () => backed = true,
    );

    final rail = tester.getRect(find.byKey(const Key('mining-depth-rail')));
    final back = tester.getRect(find.byKey(const Key('mine-site-back')));
    expect(rail.overlaps(back), isFalse, reason: 'rail $rail Back $back');

    final motherlode = tester.getRect(
      find.byKey(const Key('mining-depth-rail-motherlode')),
    );
    final before = _scrollPosition(tester).pixels;
    await tester.tapAt(motherlode.center);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(backed, isFalse, reason: 'the rail tap reached Back');
    expect(
      _scrollPosition(tester).pixels,
      isNot(closeTo(before, .5)),
      reason: 'the Motherlode rail action must run',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('keeps the below-grid landscape rail above the compact toolbar', (
    tester,
  ) async {
    // A 120dp bottom inset makes the toolbar clearance dominate Sell's. The
    // strip below the grid then starts at the toolbar's top edge, so a 44dp
    // fallback row cannot fit there; it must remain in the clear upper band.
    final state = _stateWith(landing: _progress(commissioned: true));
    await _pumpMineSite(
      tester,
      size: const Size(590, 500),
      padding: const EdgeInsets.only(bottom: 120),
      view: _siteView(state),
      dock: _dockView(state),
    );

    final rail = tester.getRect(find.byKey(const Key('mining-depth-rail')));
    final toolbar = tester.getRect(find.byKey(const Key('mine-site-toolbar')));
    expect(
      rail.overlaps(toolbar),
      isFalse,
      reason: 'rail $rail overlaps toolbar $toolbar',
    );
    for (final band in MiningBand.values) {
      final target = tester.getRect(
        find.byKey(Key('mining-depth-rail-${band.name}')),
      );
      expect(
        target.overlaps(toolbar),
        isFalse,
        reason: '${band.name} $target overlaps toolbar $toolbar',
      );
    }
  });

  testWidgets('keeps the compact rail in place as rig selection changes', (
    tester,
  ) async {
    // 590x390 is the landscape case where the top-anchored row covers a
    // surveyed perimeter cell at maximum scroll. Selection and mutation
    // state change deployability, but they must not move the rail beneath
    // the pointer.
    final state = _stateWith(landing: _progress(commissioned: true));
    final rects = <Rect>[];
    for (final configuration in const [
      (selected: false, busy: false),
      (selected: true, busy: false),
      (selected: true, busy: true),
    ]) {
      final selectedBayId = configuration.selected ? DockBayId.b1 : null;
      await _pumpMineSite(
        tester,
        size: const Size(590, 390),
        view: _siteView(
          state,
          selectedBayId: selectedBayId,
          isBusy: configuration.busy,
        ),
        dock: _dockView(
          state,
          selectedBayId: selectedBayId,
          isBusy: configuration.busy,
        ),
      );
      rects.add(tester.getRect(find.byKey(const Key('mining-depth-rail'))));
    }

    expect(rects[1], rects[0], reason: 'selecting a rig moved the rail');
    expect(rects[2], rects[0], reason: 'a busy mutation moved the rail');
  });

  testWidgets(
    'drops the compact rail below the grid when it would cover a legal '
    'centre',
    (tester) async {
      // 590x390 with no safe-area insets: anchoring the horizontal row at the
      // Sell column's left edge would cover a bottom-row perimeter cell's
      // centre at maximum scroll (the old (3,20) gap cell is now ambiguous;
      // its legal neighbour (4,21) stands in). The strip below the grid can
      // hold it, so it drops there and the cell's physical tap still resolves.
      final taps = <MiningGridCell>[];
      const cell = MiningGridCell(4, 21);
      expect(
        deployableMiningCells(_landingDefinition, openBands: 4),
        contains(cell),
        reason: 'the tapped bottom-row pocket perimeter cell must be legal',
      );
      final state = _stateWith(landing: _progress(commissioned: true));
      await _pumpMineSite(
        tester,
        size: const Size(590, 390),
        view: _siteView(state, selectedBayId: DockBayId.b1),
        dock: _dockView(state, selectedBayId: DockBayId.b1),
        onGridCellTap: taps.add,
      );

      final rail = tester.getRect(find.byKey(const Key('mining-depth-rail')));
      expect(rail.height, 44, reason: 'the compact fallback row is horizontal');

      final position = _scrollPosition(tester);
      position.jumpTo(position.maxScrollExtent);
      await tester.pump();
      final center = _cellPoint(tester, cell);
      expect(
        rail.contains(center),
        isFalse,
        reason: 'rail $rail centre $center',
      );
      _expectRailClearOfLegalCellCentres(tester, const [cell]);

      await tester.tapAt(center);
      await tester.pump();
      expect(taps, <MiningGridCell>[cell]);
      expect(tester.takeException(), isNull);
    },
  );

  for (final scenario in const [
    (band: MiningBand.pockets, cell: MiningGridCell(4, 21), surveying: 0),
    (band: MiningBand.lodes, cell: MiningGridCell(4, 12), surveying: 1),
  ]) {
    testWidgets(
      'keeps the ${scenario.band.label} jump clear of Sell for a placement tap',
      (tester) async {
        // 590x390 landscape with a sellable balance and a selected dock rig:
        // the rail action must not leave these deployable centres under the
        // landscape Sell control, where the placement tap sells cargo.
        var sold = false;
        final taps = <MiningGridCell>[];
        expect(
          deployableMiningCells(_landingDefinition, openBands: 4),
          contains(scenario.cell),
          reason:
              '${scenario.cell} must be a legal ${scenario.band.label} '
              'perimeter target',
        );
        final state = _stateWith(
          landing: _progress(commissioned: true, storedAmount: 5),
        ).copyWith(technology: TechnologyLevels(surveying: scenario.surveying));
        await _pumpMineSite(
          tester,
          size: const Size(590, 390),
          view: _siteView(state, selectedBayId: DockBayId.b1),
          dock: _dockView(state, selectedBayId: DockBayId.b1),
          onGridCellTap: taps.add,
          onSellCargo: () => sold = true,
        );

        await tester.tap(
          find.byKey(Key('mining-depth-rail-button-${scenario.band.name}')),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        final center = _cellPoint(tester, scenario.cell);
        expect(
          tester
              .getRect(find.byKey(const Key('mining-grid-map')))
              .contains(center),
          isTrue,
          reason: 'the jumped-to cell must be visible before the tap',
        );
        await tester.tapAt(center);
        await tester.pump();

        expect(sold, isFalse, reason: 'the placement tap reached Sell');
        expect(taps, <MiningGridCell>[scenario.cell]);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('keeps the Seams jump clear of enlarged landscape Sell', (
    tester,
  ) async {
    // 576x495 landscape at enlarged text: Sell's label grows upward beyond
    // the fixed bottom clearance, so the Seams jump must use the control's
    // real top edge before cell (4,17) can take a placement tap.
    var sold = false;
    final taps = <MiningGridCell>[];
    final state = _stateWith(
      landing: _progress(commissioned: true, storedAmount: 5),
    );
    await _pumpMineSite(
      tester,
      size: const Size(576, 495),
      textScale: 1.4,
      view: _siteView(state, selectedBayId: DockBayId.b1),
      dock: _dockView(state, selectedBayId: DockBayId.b1),
      onGridCellTap: taps.add,
      onSellCargo: () => sold = true,
    );

    await tester.tap(find.byKey(const Key('mining-depth-rail-button-seams')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    const cell = MiningGridCell(4, 17);
    final center = _cellPoint(tester, cell);
    expect(
      tester.getRect(find.byKey(const Key('mining-grid-map'))).contains(center),
      isTrue,
      reason: 'the jumped-to cell must be visible before the tap',
    );
    await tester.tapAt(center);
    await tester.pump();

    expect(sold, isFalse, reason: 'the placement tap reached Sell');
    expect(taps, <MiningGridCell>[cell]);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'keeps the Pockets jump bottom-safe when no rail-clear fallback fits',
    (tester) async {
      // 390x676 portrait with a sellable balance and a selected dock rig:
      // clearing the tightly packed vertical rail used to back the scroll
      // off the bottom-safe frame, parking cell (11,21)'s centre inside Sell.
      var sold = false;
      final taps = <MiningGridCell>[];
      const cell = MiningGridCell(11, 21);
      expect(
        deployableMiningCells(_landingDefinition, openBands: 4),
        contains(cell),
        reason: 'the tapped bottom-right pocket perimeter cell must be legal',
      );
      final state = _stateWith(
        landing: _progress(commissioned: true, storedAmount: 5),
      );
      await _pumpMineSite(
        tester,
        size: const Size(390, 676),
        view: _siteView(state, selectedBayId: DockBayId.b1),
        dock: _dockView(state, selectedBayId: DockBayId.b1),
        onGridCellTap: taps.add,
        onSellCargo: () => sold = true,
      );

      await tester.tap(
        find.byKey(const Key('mining-depth-rail-button-pockets')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      final center = _cellPoint(tester, cell);
      expect(
        tester
            .getRect(find.byKey(const Key('mining-grid-map')))
            .contains(center),
        isTrue,
        reason: 'the jumped-to cell must be visible before the tap',
      );
      final sell = tester.getRect(find.byKey(const Key('mine-site-sell')));
      expect(
        sell.contains(center),
        isFalse,
        reason: 'centre $center must clear Sell $sell after the jump',
      );
      await tester.tapAt(center);
      await tester.pump();

      expect(sold, isFalse, reason: 'the placement tap reached Sell');
      expect(taps, <MiningGridCell>[cell]);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('keeps the Pockets jump clear of the rail at inset sizes', (
    tester,
  ) async {
    final state = _stateWith(landing: _progress(commissioned: true));
    await _pumpMineSite(
      tester,
      size: const Size(390, 844),
      padding: const EdgeInsets.only(top: 47, bottom: 34),
      view: _siteView(state, selectedBayId: DockBayId.b1),
      dock: _dockView(state, selectedBayId: DockBayId.b1),
    );

    await tester.tap(find.byKey(const Key('mining-depth-rail-button-pockets')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    final map = tester.getRect(find.byKey(const Key('mining-grid-map')));
    final rail = tester.getRect(find.byKey(const Key('mining-depth-rail')));
    const rightColumnCells = [MiningGridCell(11, 19), MiningGridCell(11, 21)];
    final deployable = deployableMiningCells(_landingDefinition, openBands: 4);
    for (final cell in rightColumnCells) {
      expect(
        deployable,
        contains(cell),
        reason: '$cell must be a legal right-column pocket perimeter cell',
      );
      final center = _cellPoint(tester, cell);
      expect(
        map.contains(center),
        isTrue,
        reason: 'centre $cell must be visible',
      );
      expect(
        rail.contains(center),
        isFalse,
        reason: 'centre $cell at $center must clear rail $rail',
      );
    }
  });

  testWidgets('keeps both Seams placement rows visible after the jump', (
    tester,
  ) async {
    // 448x683 portrait has a tightly packed 177dp vertical rail. The first
    // rail-clear forward scroll used to move the whole row-14 placement row
    // above the viewport even though the preferred bottom-safe frame showed it.
    final state = _stateWith(landing: _progress(commissioned: true));
    await _pumpMineSite(
      tester,
      size: const Size(448, 683),
      view: _siteView(state, selectedBayId: DockBayId.b1),
      dock: _dockView(state, selectedBayId: DockBayId.b1),
    );

    await tester.tap(find.byKey(const Key('mining-depth-rail-button-seams')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    final map = tester.getRect(find.byKey(const Key('mining-grid-map')));
    for (final cell in const [MiningGridCell(0, 14), MiningGridCell(0, 17)]) {
      final center = _cellPoint(tester, cell);
      expect(
        map.contains(center),
        isTrue,
        reason: 'placement centre $cell at $center must stay visible in $map',
      );
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('keeps the Seams jump clear of Back for a placement tap', (
    tester,
  ) async {
    // Portrait with no safe-area inset at the original regression size:
    // the bottom-clearance jump used to put the upper-left Seams placement
    // centre inside the Back hex, so tapping it left the mine instead of
    // deploying the rig. At 390x640 no offset clears every collision, and
    // the preferred bottom-safe frame puts (0,14) at about (16.3, 182.8),
    // inside Back — so when the rail cannot simultaneously clear every
    // centre, the jump must still keep the framed cells clear of the
    // actionable upper chrome (Back, HUD, drop-blockers) instead of
    // restoring that preferred frame.
    var backed = false;
    final taps = <MiningGridCell>[];
    final state = _stateWith(landing: _progress(commissioned: true));
    await _pumpMineSite(
      tester,
      size: const Size(390, 640),
      view: _siteView(state, selectedBayId: DockBayId.b1),
      dock: _dockView(state, selectedBayId: DockBayId.b1),
      onGridCellTap: taps.add,
      onBack: () => backed = true,
    );

    await tester.tap(find.byKey(const Key('mining-depth-rail-button-seams')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    const cell = MiningGridCell(0, 14);
    final center = _cellPoint(tester, cell);
    final map = tester.getRect(find.byKey(const Key('mining-grid-map')));
    expect(
      map.contains(center),
      isTrue,
      reason: 'the jumped-to cell must be visible before the tap',
    );
    final back = tester.getRect(find.byKey(const Key('mine-site-back')));
    expect(
      back.contains(center),
      isFalse,
      reason: 'centre $center must clear Back $back after the jump',
    );
    await tester.tapAt(center);
    await tester.pump();

    expect(backed, isFalse, reason: 'the placement tap reached Back');
    expect(taps, <MiningGridCell>[cell]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('keeps the Lodes jump clear of the rail for a placement tap', (
    tester,
  ) async {
    // 390x714 portrait at Surveying 1: clearing Back moves the bottom-right
    // Lodes placement centre up into the vertical rail. The physical tap must
    // still deploy the rig instead of invoking the Pockets rail target.
    final taps = <MiningGridCell>[];
    const cell = MiningGridCell(11, 12);
    expect(
      deployableMiningCells(_landingDefinition, openBands: 3),
      contains(cell),
      reason: 'the bottom-right lode perimeter cell must be legal',
    );
    final state = _stateWith(
      landing: _progress(commissioned: true),
    ).copyWith(technology: TechnologyLevels(surveying: 1));
    await _pumpMineSite(
      tester,
      size: const Size(390, 714),
      view: _siteView(state, selectedBayId: DockBayId.b1),
      dock: _dockView(state, selectedBayId: DockBayId.b1),
      onGridCellTap: taps.add,
    );

    await tester.tap(find.byKey(const Key('mining-depth-rail-button-lodes')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    final center = _cellPoint(tester, cell);
    final map = tester.getRect(find.byKey(const Key('mining-grid-map')));
    expect(
      map.contains(center),
      isTrue,
      reason: 'the jumped-to cell must be visible before the tap',
    );
    final pockets = tester.getRect(
      find.byKey(const Key('mining-depth-rail-pockets')),
    );
    expect(
      pockets.contains(center),
      isFalse,
      reason: 'centre $center must clear Pockets $pockets after the jump',
    );
    await tester.tapAt(center);
    await tester.pump();

    expect(taps, <MiningGridCell>[cell]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('keeps the Lodes jump clear of the cargo gauge for placement', (
    tester,
  ) async {
    // 360x640 portrait with a 24dp status bar at Surveying 1: the bottom-safe
    // Lodes frame otherwise parks the right deposit's upper perimeter centres
    // inside the cargo gauge, so a placement tap never reaches the grid.
    final taps = <MiningGridCell>[];
    final state = _stateWith(
      landing: _progress(commissioned: true),
    ).copyWith(technology: const TechnologyLevels(surveying: 1));
    await _pumpMineSite(
      tester,
      size: const Size(360, 640),
      padding: const EdgeInsets.only(top: 24),
      view: _siteView(state, selectedBayId: DockBayId.b1),
      dock: _dockView(state, selectedBayId: DockBayId.b1),
      onGridCellTap: taps.add,
    );

    final position = _scrollPosition(tester);
    position.jumpTo(0);
    await tester.pump();
    final beforeJump = position.pixels;
    await tester.tap(find.byKey(const Key('mining-depth-rail-button-lodes')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(
      position.pixels,
      isNot(closeTo(beforeJump, .5)),
      reason: 'the Lodes rail press must move the entry frame',
    );

    final cargo = tester.getRect(find.byKey(const Key('mine-site-cargo')));
    final cash = tester.getRect(find.byKey(const Key('mining-cash-chip')));
    const upperCells = [MiningGridCell(4, 8), MiningGridCell(6, 8)];
    final deployable = deployableMiningCells(_landingDefinition, openBands: 3);
    for (final cell in upperCells) {
      expect(
        deployable,
        contains(cell),
        reason: '$cell must be a legal lode top perimeter cell',
      );
      final center = _cellPoint(tester, cell);
      expect(
        cargo.contains(center),
        isFalse,
        reason: 'centre $cell at $center must clear cargo $cargo',
      );
      expect(
        cash.contains(center),
        isFalse,
        reason: 'centre $cell at $center must clear cash chip $cash',
      );
      await tester.tapAt(center);
      await tester.pump();
    }

    expect(taps, const [MiningGridCell(4, 8), MiningGridCell(6, 8)]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('keeps the locked Lodes unlock notice visible after the jump', (
    tester,
  ) async {
    // 590x390 landscape at Surveying 0: the bottom-placement adjustment is
    // meaningless for the locked Lodes band, but it used to scroll the label
    // row — including the touch player's only Surveying copy — offscreen.
    final state = _stateWith(landing: _progress());
    await _pumpMineSite(
      tester,
      size: const Size(590, 390),
      view: _siteView(state),
      dock: _dockView(state),
    );

    await tester.tap(find.byKey(const Key('mining-depth-rail-button-lodes')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    final notice = tester.getRect(
      find.byKey(const Key('mining-band-lock-lodes')),
    );
    final map = tester.getRect(find.byKey(const Key('mining-grid-map')));
    expect(
      map.contains(notice.center),
      isTrue,
      reason: 'locked-band notice $notice must stay visible in map $map',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('keeps the locked Lodes notice clear of the portrait rail', (
    tester,
  ) async {
    // 390x640 portrait uses the compact horizontal rail at the same top edge
    // as the locked-band label frame. The jump must keep the Surveying copy
    // visible instead of parking its centre under a rail target.
    final state = _stateWith(landing: _progress());
    await _pumpMineSite(
      tester,
      size: const Size(390, 640),
      view: _siteView(state),
      dock: _dockView(state),
    );

    await tester.tap(find.byKey(const Key('mining-depth-rail-button-lodes')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    final notice = tester.getRect(
      find.byKey(const Key('mining-band-lock-lodes')),
    );
    for (final band in MiningBand.values) {
      final button = tester.getRect(
        find.byKey(Key('mining-depth-rail-button-${band.name}')),
      );
      expect(
        button.contains(notice.center),
        isFalse,
        reason: 'locked notice $notice must clear ${band.name} rail $button',
      );
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('keeps the left-inset portrait compact rail clear of Sell', (
    tester,
  ) async {
    // 390x660 portrait with a left safe-area inset and a 59dp status bar:
    // four jump targets cannot make a column above Sell, and the
    // top-anchored compact row covers legal seam centres at maximum scroll,
    // so the rail drops into the strip below the grid — the same strip the
    // portrait Sell column sits in, stacked above the map. The inset leaves
    // a 190dp strip beside Sell, so the row relocates with shrunk gaps
    // ending exactly at Sell's left edge, and the freed cell centre takes a
    // placement tap instead of feeding the rail. Sell's left edge is
    // font-metric dependent, so derive it the same way the screen does and
    // size the inset from it: viewportInsets.left is the inset plus the 58dp
    // back chrome, leaving sellLeft - 58 - inset for the strip. 390dp is the
    // narrowest portrait where the metrics still leave the four targets
    // room beside Sell.
    const width = 390.0;
    final bodyMedium = ThemeData(
      brightness: Brightness.dark,
      fontFamily: 'Orbitron',
    ).textTheme.bodyMedium;
    final sellLeft = portraitMineSellLeft(
      width,
      const TextScaler.linear(1),
      bodyMedium,
    );
    final leftInset = math.max(0.0, sellLeft - 248);
    const topInset = 59.0;
    var sold = false;
    final taps = <MiningGridCell>[];
    final state = _stateWith(
      landing: _progress(
        commissioned: true,
        storedAmount: 5,
        rigs: const [
          MiningRigPlacement(tier: RigTier.t1, cell: MiningGridCell(0, 14)),
        ],
      ),
    );
    await _pumpMineSite(
      tester,
      size: const Size(width, 660),
      padding: EdgeInsets.only(left: leftInset, top: topInset),
      view: _siteView(state, selectedBayId: DockBayId.b1),
      dock: _dockView(state, selectedBayId: DockBayId.b1),
      onGridCellTap: taps.add,
      onSellCargo: () => sold = true,
      textScale: 1.0,
    );

    final position = _scrollPosition(tester);
    position.jumpTo(position.maxScrollExtent);
    await tester.pump();
    final rail = tester.getRect(find.byKey(const Key('mining-depth-rail')));
    expect(rail.height, 44, reason: 'the compact fallback row is horizontal');
    final surface = tester.getRect(
      find.byKey(const Key('mining-grid-surface')),
    );
    expect(
      rail.top,
      greaterThanOrEqualTo(surface.bottom - .01),
      reason: 'the shrunk row must drop below the grid at maximum scroll',
    );
    final sell = _sellControlRect(tester);
    expect(rail.overlaps(sell), isFalse, reason: 'rail $rail Sell $sell');

    // The row would otherwise sit right-anchored at the clear edge in the
    // 44dp band at railTop. Find the deployable centre it was covering at
    // maximum scroll — font metrics decide which row's centres land in the
    // band — and check its physical tap now places the rig instead of
    // feeding the rail.
    final topRow = Rect.fromLTWH(182, 134 + topInset, 200, 44);
    final covered = _landingRigCells
        .where((cell) => topRow.contains(_cellPoint(tester, cell)))
        .toList();
    expect(
      covered,
      isNotEmpty,
      reason: 'the scenario needs a covered legal centre at maximum scroll',
    );
    final center = _cellPoint(tester, covered.first);
    expect(rail.contains(center), isFalse, reason: 'rail $rail centre $center');
    await tester.tapAt(center);
    await tester.pump();
    expect(taps, <MiningGridCell>[covered.first]);

    // A physical tap on the Pockets target's trailing edge — the strip the
    // full-width fallback row landed under — runs the band jump, never the
    // Sell.
    final pockets = tester.getRect(
      find.byKey(const Key('mining-depth-rail-pockets')),
    );
    expect(pockets.overlaps(sell), isFalse);
    _scrollPosition(tester).jumpTo(0);
    await tester.pump();
    await tester.tapAt(Offset(pockets.right - 4, pockets.center.dy));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(sold, isFalse, reason: 'the rail tap reached the Sell control');
    expect(
      _scrollPosition(tester).pixels,
      greaterThan(0),
      reason: 'the Pockets band action must run',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'keeps the portrait compact rail over the grid when the strip cannot '
    'hold it',
    (tester) async {
      // 360x640 portrait with a 47dp status bar and a left safe-area inset
      // sized to leave a 160dp strip below the grid — under the four
      // targets' 176dp minimum — so the row cannot relocate and stays
      // anchored over the grid, where scrolling still rescues the covered
      // centre. The inset derives from the font-dependent Sell edge and the
      // strip's safe-area left edge.
      final bodyMedium = ThemeData(
        brightness: Brightness.dark,
        fontFamily: 'Orbitron',
      ).textTheme.bodyMedium;
      final sellLeft = portraitMineSellLeft(
        360,
        const TextScaler.linear(1),
        bodyMedium,
      );
      final leftInset = math.max(0.0, sellLeft - 160);
      final taps = <MiningGridCell>[];
      final state = _stateWith(
        landing: _progress(
          commissioned: true,
          rigs: const [
            MiningRigPlacement(tier: RigTier.t1, cell: MiningGridCell(0, 14)),
          ],
        ),
      );
      await _pumpMineSite(
        tester,
        size: const Size(360, 640),
        padding: EdgeInsets.only(left: leftInset, top: 47),
        view: _siteView(state, selectedBayId: DockBayId.b1),
        dock: _dockView(state, selectedBayId: DockBayId.b1),
        onGridCellTap: taps.add,
        textScale: 1.0,
      );

      final position = _scrollPosition(tester);
      position.jumpTo(position.maxScrollExtent);
      await tester.pump();
      final rail = tester.getRect(find.byKey(const Key('mining-depth-rail')));
      expect(rail.height, 44, reason: 'the compact fallback row is horizontal');
      final surface = tester.getRect(
        find.byKey(const Key('mining-grid-surface')),
      );
      expect(
        rail.top,
        lessThan(surface.bottom),
        reason: 'the strip cannot hold the row, so it must stay above Sell',
      );
      final sell = _sellControlRect(tester);
      expect(rail.overlaps(sell), isFalse, reason: 'rail $rail Sell $sell');

      // A deployable centre stays under the row at maximum scroll — font
      // metrics decide which row's centres land in the band — and a short
      // scroll back up moves it clear so the placement tap resolves.
      final covered = _landingRigCells
          .where((cell) => rail.contains(_cellPoint(tester, cell)))
          .toList();
      expect(
        covered,
        isNotEmpty,
        reason: 'the scenario needs a covered legal centre at maximum scroll',
      );
      final cell = covered.first;
      var center = _cellPoint(tester, cell);
      var guard = 0;
      while (rail.contains(center) && guard++ < 10) {
        position.jumpTo(position.pixels - 40);
        await tester.pump();
        center = _cellPoint(tester, cell);
      }
      expect(rail.contains(center), isFalse);
      expect(sell.contains(center), isFalse);
      await tester.tapAt(center);
      await tester.pump();
      expect(taps, <MiningGridCell>[cell]);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('measures the below-grid rail from the safe-area left edge', (
    tester,
  ) async {
    // At large text scale the Sell label eats most of the strip. Starting at
    // the Back button's right edge leaves far less than the four-target row,
    // while the strip itself begins at the safe-area edge because Back does
    // not reach this low band.
    const width = 430.0;
    const textScale = 1.4;
    final bodyMedium = ThemeData(
      brightness: Brightness.dark,
      fontFamily: 'Orbitron',
    ).textTheme.bodyMedium;
    final sellLeft = portraitMineSellLeft(
      width,
      const TextScaler.linear(textScale),
      bodyMedium,
    );
    final leftInset = math.max(0.0, sellLeft - 180);
    final state = _stateWith(landing: _progress(commissioned: true));
    // 600dp of height keeps the measured rail band under four 36dp targets
    // at the twelve-column scale, so the below-grid fallback still runs.
    await _pumpMineSite(
      tester,
      size: const Size(width, 600),
      padding: EdgeInsets.only(left: leftInset),
      view: _siteView(state),
      dock: _dockView(state),
      textScale: textScale,
    );

    final position = _scrollPosition(tester);
    position.jumpTo(position.maxScrollExtent);
    await tester.pump();
    final rail = tester.getRect(find.byKey(const Key('mining-depth-rail')));
    final surface = tester.getRect(
      find.byKey(const Key('mining-grid-surface')),
    );
    expect(rail.left, closeTo(leftInset, .5));
    expect(
      rail.top,
      greaterThanOrEqualTo(surface.bottom - .5),
      reason:
          'the 180dp strip must hold the row below the grid instead of '
          'leaving it over the locked-band notice',
    );
  });

  testWidgets('keeps the zero-inset 480x350 rail off every legal cell centre', (
    tester,
  ) async {
    // 480x350 with no safe-area insets leaves 43.5dp between the cargo
    // gauge (bottom 126) and the bottom row's centre (169.5) at maximum
    // scroll: half a dp short of the 44dp compact row. Top-anchoring the row
    // at 126 put its lower edge at 170, so the Lodes target swallowed the
    // legal (5,21) centre tap at (258.5, 169.5).
    final taps = <MiningGridCell>[];
    final state = _stateWith(
      cash: 412,
      landing: _progress(
        commissioned: true,
        rigs: const [
          MiningRigPlacement(tier: RigTier.t1, cell: MiningGridCell(7, 21)),
        ],
      ),
    );
    await _pumpMineSite(
      tester,
      size: const Size(480, 350),
      view: _siteView(state),
      dock: _dockView(state),
      onGridCellTap: taps.add,
    );

    final rail = tester.getRect(find.byKey(const Key('mining-depth-rail')));
    expect(rail.height, 44, reason: 'the compact fallback row is horizontal');
    for (final band in MiningBand.values) {
      final target = tester.getRect(
        find.byKey(Key('mining-depth-rail-${band.name}')),
      );
      expect(target.width, greaterThanOrEqualTo(44 - .01));
      expect(target.height, greaterThanOrEqualTo(44 - .01));
    }
    for (final chrome in _hudRects(tester)) {
      expect(rail.overlaps(chrome), isFalse, reason: 'rail $rail vs $chrome');
    }

    final position = _scrollPosition(tester);
    position.jumpTo(position.maxScrollExtent);
    await tester.pump();
    final center = _cellPoint(tester, const MiningGridCell(7, 21));
    expect(rail.contains(center), isFalse, reason: 'rail $rail centre $center');
    await tester.tapAt(center);
    await tester.pump();
    expect(taps, <MiningGridCell>[const MiningGridCell(7, 21)]);
    // The compact row fits below the grid's maximum-scroll bottom, so it
    // cannot reach any legal target's centre.
    final surface = tester.getRect(
      find.byKey(const Key('mining-grid-surface')),
    );
    expect(rail.top, greaterThanOrEqualTo(surface.bottom - .01));
    _expectRailClearOfLegalCellCentres(tester, const [MiningGridCell(7, 21)]);
    expect(tester.takeException(), isNull);
  });

  for (final inset in const [44.0, 60.0]) {
    testWidgets(
      'keeps the ${inset.toInt()}dp-inset compact rail clear of Sell',
      (tester) async {
        // 480x350 with a left safe-area inset pushes the below-grid fallback
        // row right of the map's clear left edge: at 44dp it spans x 44..244
        // and at 60dp x 60..260, while the landscape Sell column starts at
        // x=236. The row must size its gaps from the space between the safe
        // left edge and Sell, keeping four 44dp targets and never covering
        // Sell, so a Pockets tap cannot land on the Sell control.
        final taps = <MiningGridCell>[];
        var sold = false;
        final state = _stateWith(
          cash: 412,
          landing: _progress(
            commissioned: true,
            storedAmount: 5,
            rigs: const [
              MiningRigPlacement(tier: RigTier.t1, cell: MiningGridCell(7, 21)),
            ],
          ),
        );
        await _pumpMineSite(
          tester,
          size: const Size(480, 350),
          padding: EdgeInsets.only(left: inset),
          view: _siteView(state),
          dock: _dockView(state),
          onGridCellTap: taps.add,
          onSellCargo: () => sold = true,
        );

        final rail = tester.getRect(find.byKey(const Key('mining-depth-rail')));
        final sell = _sellControlRect(tester);
        expect(
          rail.height,
          44,
          reason: 'the compact fallback row is horizontal',
        );
        expect(rail.left, inset);
        expect(rail.overlaps(sell), isFalse, reason: 'rail $rail Sell $sell');
        for (final band in MiningBand.values) {
          final target = tester.getRect(
            find.byKey(Key('mining-depth-rail-${band.name}')),
          );
          expect(target.width, greaterThanOrEqualTo(44 - .01));
          expect(target.height, greaterThanOrEqualTo(44 - .01));
          expect(
            target.overlaps(sell),
            isFalse,
            reason: '${band.name} $target covers Sell $sell',
          );
        }

        // Tapping the Pockets target centre runs the band action, never the
        // Sell control that shares this HUD strip.
        final pockets = tester.getRect(
          find.byKey(const Key('mining-depth-rail-pockets')),
        );
        final before = _scrollPosition(tester).pixels;
        await tester.tapAt(pockets.center);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        expect(
          sold,
          isFalse,
          reason: 'Pockets centre ${pockets.center} hit Sell',
        );
        expect(taps, isEmpty, reason: 'the Pockets tap must not reach the map');
        expect(
          _scrollPosition(tester).pixels,
          isNot(closeTo(before, .5)),
          reason: 'the Pockets band action must run',
        );

        // The row also stays clear of every legal cell centre at max scroll.
        final position = _scrollPosition(tester);
        position.jumpTo(position.maxScrollExtent);
        await tester.pump();
        final center = _cellPoint(tester, const MiningGridCell(7, 21));
        expect(
          rail.contains(center),
          isFalse,
          reason: 'rail $rail centre $center',
        );
        _expectRailClearOfLegalCellCentres(tester, const [
          MiningGridCell(7, 21),
        ]);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'reserves landscape bottom chrome without double-counting insets',
    (tester) async {
      const padBottom = 21.0;
      const size = Size(874, 402);
      const textScale = 1.3;
      final state = _stateWith(landing: _progress(commissioned: true));
      await _pumpMineSite(
        tester,
        size: size,
        padding: const EdgeInsets.only(bottom: padBottom),
        view: _siteView(state),
        dock: _dockView(state),
        textScale: textScale,
      );

      final sellClearance = size.height - _sellControlRect(tester).top + 4;
      final bottomInset = math.max(
        padBottom + 16 + MiningNavigationBar.compactHeight,
        sellClearance,
      );
      final expectedMax =
          126 + miningGridSceneHeight + bottomInset - size.height;
      expect(
        _scrollPosition(tester).maxScrollExtent,
        closeTo(expectedMax, .5),
        reason:
            'the bottom safe area is part of the toolbar clearance, not '
            'added again when Sell is lower',
      );
    },
  );

  testWidgets(
    'keeps landscape edge rigs scrollable clear of the toolbar and rail',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(874, 402);
      tester.view.padding = const FakeViewPadding(
        left: 44,
        top: 0,
        right: 44,
        bottom: 21,
      );
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        tester.view.resetPadding();
      });
      final initial = MiningSave.initial(nowUtc: _start);
      final state = initial.copyWith(
        technology: const TechnologyLevels(surveying: 5),
        sites: {
          ...initial.sites,
          MiningSiteId.landingBasin: _progress(
            stage: MiningSiteStage.built,
            commissioned: true,
            rigs: const [
              MiningRigPlacement(tier: RigTier.t1, cell: MiningGridCell(4, 1)),
              MiningRigPlacement(tier: RigTier.t1, cell: MiningGridCell(7, 21)),
            ],
          ),
        },
      );
      final cellTaps = <MiningGridCell>[];
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(brightness: Brightness.dark, fontFamily: 'Orbitron'),
          builder: (context, child) =>
              Material(type: MaterialType.transparency, child: child!),
          home: MineSiteScreen(
            view: _siteView(state),
            fleetDock: _dockView(state),
            cash: 100,
            onGridCellTap: cellTaps.add,
            onBayTap: (_) {},
            onSpawnRig: () {},
            onBuildRig: (_) {},
            onSellCargo: () {},
            onBack: () {},
            onSettings: () {},
          ),
        ),
      );
      await tester.pump();

      final cavern = tester.getRect(find.byKey(const Key('mine-site-cavern')));
      final cargo = tester.getRect(find.byKey(const Key('mine-site-cargo')));
      final rail = tester.getRect(find.byKey(const Key('mining-depth-rail')));
      expect(rail.top, greaterThanOrEqualTo(cargo.bottom));
      expect(rail.bottom, lessThanOrEqualTo(402 - 21));
      final buttons = [
        for (final band in MiningBand.values.reversed)
          tester.getRect(find.byKey(Key('mining-depth-rail-${band.name}'))),
      ];
      // The twelve-column landscape clear band is too short for a four-target
      // column, so the compact high row runs instead: one top, four targets.
      expect(buttons.map((rect) => rect.top).toSet(), hasLength(1));
      expect(rail.height, 44, reason: 'the compact row is 44dp tall');
      for (var i = 0; i < buttons.length; i++) {
        expect(buttons[i].height, greaterThanOrEqualTo(44 - .01));
        if (i > 0) {
          expect(
            buttons[i].left,
            greaterThan(buttons[i - 1].right),
            reason: 'row targets read left-to-right without overlapping',
          );
        }
        for (final chrome in _hudRects(tester)) {
          expect(
            buttons[i].overlaps(chrome),
            isFalse,
            reason: 'button vs $chrome',
          );
        }
      }
      expect(buttons.last.bottom, lessThanOrEqualTo(402 - 21));
      final band = _unoccludedLandscapeBand(
        cavern.size,
        left: 44,
        bottom: 157,
      ).shift(cavern.topLeft);
      await _expectEdgeCellsTappable(
        tester,
        band: band,
        cavern: cavern,
        hud: _hudRects(tester),
        cellTaps: cellTaps,
        overlays: _edgeCellOverlays,
      );
    },
  );

  for (final size in const [Size(360, 640), Size(390, 844), Size(430, 932)]) {
    testWidgets('scrolls top and bottom edge rigs clear of portrait HUD at '
        '${size.width.toInt()}x${size.height.toInt()}', (tester) async {
      final initial = MiningSave.initial(nowUtc: _start);
      // Surveying 5 exposes the full field; rigs on the top and bottom
      // perimeter-legal edge cells each mine their adjacent resource.
      final state = initial.copyWith(
        technology: const TechnologyLevels(surveying: 5),
        sites: {
          ...initial.sites,
          MiningSiteId.landingBasin: _progress(
            stage: MiningSiteStage.built,
            commissioned: true,
            rigs: const [
              MiningRigPlacement(tier: RigTier.t1, cell: MiningGridCell(4, 1)),
              MiningRigPlacement(tier: RigTier.t1, cell: MiningGridCell(7, 21)),
            ],
          ),
        },
      );
      final cellTaps = <MiningGridCell>[];
      await _pumpMineSite(
        tester,
        size: size,
        view: _siteView(state),
        dock: _dockView(state),
        onGridCellTap: cellTaps.add,
      );

      final cavern = tester.getRect(find.byKey(const Key('mine-site-cavern')));
      final cargo = tester.getRect(find.byKey(const Key('mine-site-cargo')));
      final sell = _sellControlRect(tester);
      final band = Rect.fromLTRB(0, cargo.bottom + 8, size.width, sell.top);
      await _expectEdgeCellsTappable(
        tester,
        band: band,
        cavern: cavern,
        hud: _hudRects(tester),
        cellTaps: cellTaps,
        overlays: _edgeCellOverlays,
      );
    });
  }

  testWidgets('frames the highest open band once per site entry', (
    tester,
  ) async {
    final state = _stateWithTwoSites(landingCargo: 0, carbonCargo: 0);
    await _pumpMineSite(
      tester,
      size: const Size(390, 844),
      view: _siteView(state),
      dock: _dockView(state),
    );
    final topPadding = tester
        .getRect(find.byKey(const Key('mine-site-cargo')))
        .bottom;
    // The fresh pockets label target is clamped to the maximum extent.
    final position = _scrollPosition(tester);
    expect(
      position.pixels,
      closeTo(position.maxScrollExtent, .5),
      reason: 'the fresh pockets frame pins the maximum extent',
    );
    expect(position.pixels, greaterThan(0));

    // A commissioned site's open Motherlode frames row zero instead.
    await tester.pumpWidget(const SizedBox.shrink());
    final surveyed = state.copyWith(
      sites: {
        ...state.sites,
        MiningSiteId.landingBasin: _progress(commissioned: true),
      },
    );
    await _pumpMineSite(
      tester,
      size: const Size(390, 844),
      view: _siteView(surveyed),
      dock: _dockView(surveyed),
    );
    // Motherlode row 0 target is zero: the scroll-content padding places
    // the label below the HUD clearance instead of under it.
    expect(_scrollPosition(tester).pixels, 0);
    expect(
      tester.getRect(find.byKey(const Key('mining-band-label-motherlode'))).top,
      closeTo(
        tester.getRect(find.byKey(const Key('mining-grid-map'))).top +
            topPadding,
        .5,
      ),
    );
  });

  testWidgets('live Surveying updates the rail without stealing the scroll', (
    tester,
  ) async {
    final state = _stateWith(landing: _progress(commissioned: true));
    await _pumpMineSite(
      tester,
      size: const Size(390, 844),
      view: _siteView(state),
      dock: _dockView(state),
    );
    _scrollPosition(tester).jumpTo(_scrollPosition(tester).pixels + 120);
    await tester.pump();
    final scrolled = _scrollPosition(tester).pixels;

    final surveyed = state.copyWith(
      technology: const TechnologyLevels(surveying: 2),
    );
    await _pumpMineSite(
      tester,
      size: const Size(390, 844),
      view: _siteView(surveyed),
      dock: _dockView(surveyed),
    );

    expect(_scrollPosition(tester).pixels, scrolled);
    expect(find.text('Surveying 1 opens the lodes'), findsNothing);
    expect(find.text('Surveying 2 opens the motherlode'), findsNothing);
  });

  testWidgets('right-column legal cells stay tappable beside the rail', (
    tester,
  ) async {
    final taps = <MiningGridCell>[];
    final state = _stateWith(landing: _progress(commissioned: true));
    await _pumpMineSite(
      tester,
      size: const Size(360, 640),
      view: _siteView(state),
      dock: _dockView(state),
      onGridCellTap: taps.add,
    );

    final deployable = deployableMiningCells(_landingDefinition, openBands: 4);
    for (final cell in const [MiningGridCell(10, 14), MiningGridCell(11, 21)]) {
      expect(
        deployable,
        contains(cell),
        reason: '$cell must be a legal rail-column perimeter cell',
      );
      taps.clear();
      await tester.tapAt(await _scrollToCell(tester, cell));
      await tester.pump();
      expect(taps, <MiningGridCell>[cell], reason: '$cell');
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('keeps the scroll position across the next-second view refresh', (
    tester,
  ) async {
    final state = _stateWith(
      landing: _progress(
        commissioned: true,
        rigs: const [
          MiningRigPlacement(tier: RigTier.t1, cell: MiningGridCell(0, 14)),
        ],
      ),
    );
    await _pumpMineSite(
      tester,
      size: const Size(390, 844),
      view: _siteView(state),
      dock: _dockView(state),
    );

    // The entry frame clamps to the maximum extent at this size, so an
    // upward drag cannot move from it. Drop to the top first: the drag then
    // produces a measured offset that would reveal a reframe on rebuild.
    _scrollPosition(tester).jumpTo(0);
    await tester.pump();
    await tester.drag(
      find.byKey(const Key('mining-grid-scroll')),
      const Offset(0, -120),
    );
    await tester.pump();
    final scrolled = _scrollPosition(tester).pixels;
    expect(scrolled, greaterThan(0));

    // The one-second foreground refresh supplies a fresh view instance
    // behind the same site key: the widget-local scroll must not jump.
    await _pumpMineSite(
      tester,
      size: const Size(390, 844),
      view: _siteView(state),
      dock: _dockView(state),
    );
    expect(_scrollPosition(tester).pixels, scrolled);
  });

  testWidgets('frames a fresh scroll on site change and re-entry', (
    tester,
  ) async {
    final state = _stateWithTwoSites(landingCargo: 0, carbonCargo: 0);
    await _pumpMineSite(
      tester,
      size: const Size(390, 844),
      view: _siteView(state),
      dock: _dockView(state),
    );
    final landingFrame = _scrollPosition(tester).pixels;
    _scrollPosition(tester).jumpTo(landingFrame + 100);
    await tester.pump();

    // The keyed map remounts on a site swap with its own fresh frame.
    await _pumpMineSite(
      tester,
      size: const Size(390, 844),
      view: _siteView(state, siteId: MiningSiteId.carbonRidge),
      dock: _dockView(state),
    );
    final carbonFrame = _scrollPosition(tester).pixels;
    expect(carbonFrame, isNot(landingFrame + 100));
    expect(carbonFrame, greaterThan(0));
    expect(
      carbonFrame,
      closeTo(_scrollPosition(tester).maxScrollExtent, .5),
      reason: 'Carbon Ridge opens only Pockets at Surveying 0',
    );

    // Re-entry after the map unmounts also frames fresh.
    await tester.pumpWidget(const SizedBox.shrink());
    await _pumpMineSite(
      tester,
      size: const Size(390, 844),
      view: _siteView(state),
      dock: _dockView(state),
    );
    expect(_scrollPosition(tester).pixels, closeTo(landingFrame, .5));
  });

  testWidgets(
    'keeps the visible band and animated layer across an orientation change',
    (tester) async {
      final state = _stateWith(landing: _progress(commissioned: true));
      await _pumpMineSite(
        tester,
        size: const Size(390, 844),
        view: _siteView(state),
        dock: _dockView(state),
      );
      final layerFinder = find.byKey(
        const Key('landing-basin-grid-visual-layer'),
      );
      final layer = tester.state(layerFinder);
      _scrollPosition(tester).jumpTo(100);
      await tester.pump();
      final portraitRow = _sceneRowAtViewportCenter(tester);

      // Crossing the breakpoint must keep the map in its slot: a remount
      // would reframe the highest open band and reset transient animation.
      // The scroll offset itself must be recomputed because the scene scale
      // and chrome insets change with orientation.
      tester.view.physicalSize = const Size(844, 390);
      await tester.pump();
      expect(find.byKey(const Key('mine-site-right-rail')), findsOneWidget);
      expect(find.byKey(const Key('mine-site-back')), findsNothing);
      expect(identical(tester.state(layerFinder), layer), isTrue);
      expect(_sceneRowAtViewportCenter(tester), closeTo(portraitRow, .05));

      tester.view.physicalSize = const Size(390, 844);
      await tester.pump();
      expect(find.byKey(const Key('mine-site-back')), findsOneWidget);
      expect(identical(tester.state(layerFinder), layer), isTrue);
      expect(_sceneRowAtViewportCenter(tester), closeTo(portraitRow, .05));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('fits the scroll map at every supported viewport', (
    tester,
  ) async {
    final state = _stateWith(
      cash: 412,
      landing: _progress(
        commissioned: true,
        rigs: const [
          MiningRigPlacement(tier: RigTier.t1, cell: MiningGridCell(0, 14)),
        ],
      ),
    );
    for (final size in const [
      Size(360, 640),
      Size(390, 844),
      Size(430, 932),
      Size(874, 402),
      Size(1024, 768),
    ]) {
      await _pumpMineSite(
        tester,
        size: size,
        view: _siteView(state),
        dock: _dockView(state),
      );
      expect(tester.takeException(), isNull, reason: '$size');

      final map = tester.getRect(find.byKey(const Key('mining-grid-map')));
      final background = tester.getRect(
        find.byKey(const Key('mining-grid-background')),
      );
      final surface = tester.getRect(
        find.byKey(const Key('mining-grid-surface')),
      );
      expect(background.size, map.size, reason: 'full-bleed $size');
      expect(surface.width, lessThanOrEqualTo(miningGridSceneWidth + .01));
      expect(surface.left, greaterThanOrEqualTo(map.left - .01));
      expect(surface.right, lessThanOrEqualTo(map.right + .01));
      expect(
        find.byKey(const Key('mining-grid-scroll')),
        findsOneWidget,
        reason: 'scroll-only map $size',
      );
      expect(find.byKey(const Key('mining-depth-rail')), findsOneWidget);

      final cell = surface.width / MiningContentRegistry.mineGridWidth;
      expect(cell, lessThanOrEqualTo(miningGridCellSize + .01));
      if (size.width == 360) {
        // The 12-column scene leaves a 30dp cell at the narrowest supported
        // phone; the scene never scales below the viewport width.
        expect(cell, closeTo(30, .01), reason: '360 cell $cell');
      }
    }
  });

  testWidgets(
    'sweeps the 390x730 rail clear of multi-cell slot and HP readouts',
    (tester) async {
      final site = _content.site(MiningSiteId.landingBasin);
      // The rightmost 3x3 lode: the multi-cell readouts the rail can meet.
      final lode = site.deposits.firstWhere(
        (deposit) => deposit.size == 3 && deposit.x == 9,
      );
      final lodeIndex = site.deposits.indexOf(lode);
      final rigCell = deployableMiningCells(site, openBands: 3).firstWhere(
        (cell) =>
            cell.y == lode.y + lode.size &&
            uniqueAdjacentDeposit(deposits: site.deposits, cell: cell) == lode,
      );
      final state = _stateWith(
        landing: _progress(
          mines: _mineStates(
            {lodeIndex: 0},
            exhausted: {0, 1, 6, 7},
            refillAtUtc: _start.add(const Duration(hours: 1)),
          ),
          rigs: [MiningRigPlacement(tier: RigTier.t1, cell: rigCell)],
        ),
      );
      final view = _siteView(state);
      await _pumpMineSite(
        tester,
        size: const Size(390, 730),
        textScale: 1,
        freshMount: true,
        view: view,
        dock: _dockView(state),
      );
      final position = _scrollPosition(tester);
      final chipKey = Key('mining-rig-chip-${rigCell.x}-${rigCell.y}');
      final idleKey = Key('mining-rig-idle-${rigCell.x}-${rigCell.y}');
      final hpKey = Key('mining-deposit-hp-${lode.x}-${lode.y}-${lode.size}');
      final viewport = Offset.zero & const Size(390, 730);
      for (var offset = 0.0; offset <= position.maxScrollExtent; offset += 12) {
        position.jumpTo(offset);
        await tester.pump();
        _expectSlotLabelsSafe(
          tester,
          view: view,
          size: const Size(390, 730),
          content: _content,
          allowHitOverlap: true,
        );
        if (!tester.any(find.byKey(hpKey))) continue;
        final hp = tester.getRect(find.byKey(hpKey));
        if (!hp.overlaps(viewport)) continue;
        final surface = tester.getRect(
          find.byKey(const Key('mining-grid-surface')),
        );
        final cell = surface.width / MiningContentRegistry.mineGridWidth;
        final footprint = Rect.fromLTWH(
          surface.left + lode.x * cell,
          surface.top + lode.y * cell,
          lode.size * cell,
          lode.size * cell,
        );
        expect(
          footprint.inflate(.01).contains(hp.topLeft) &&
              footprint.inflate(.01).contains(hp.bottomRight),
          isTrue,
          reason: 'lode HP $hp must stay inside $footprint at $offset',
        );
        for (final key in [chipKey, idleKey]) {
          if (!tester.any(find.byKey(key))) continue;
          final chrome = tester.getRect(find.byKey(key));
          expect(
            hp.overlaps(chrome),
            isFalse,
            reason: 'lode HP $hp overlaps $key $chrome at $offset',
          );
        }
      }
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('sweeps the 590x390 compact landscape rail clear of readouts', (
    tester,
  ) async {
    final state = _stateWith(landing: _progress(mines: _seamsHistory));
    final view = _siteView(state);
    await _pumpMineSite(
      tester,
      size: const Size(590, 390),
      view: view,
      dock: _dockView(state),
    );
    final position = _scrollPosition(tester);
    Future<void> check() async {
      _expectSlotLabelsSafe(
        tester,
        view: view,
        size: const Size(590, 390),
        content: _content,
        allowHitOverlap: true,
      );
    }

    for (var offset = 0.0; offset <= position.maxScrollExtent; offset += 12) {
      position.jumpTo(offset);
      await tester.pump();
      await check();
    }

    // Put the left seam's bottom 8dp below the horizontal marker row so its
    // bottom HP block sits across the discs.
    position.jumpTo(position.maxScrollExtent / 2);
    await tester.pump();
    var surface = tester.getRect(find.byKey(const Key('mining-grid-surface')));
    final cell = surface.width / MiningContentRegistry.mineGridWidth;
    final seamBottom = surface.top + (15 + 2) * cell;
    final discBottom = tester
        .getRect(find.byKey(const Key('mining-depth-disc-motherlode')))
        .bottom;
    position.jumpTo(
      (position.pixels + seamBottom - (discBottom + 8))
          .clamp(position.minScrollExtent, position.maxScrollExtent)
          .toDouble(),
    );
    await tester.pump();
    surface = tester.getRect(find.byKey(const Key('mining-grid-surface')));
    final raisedBottom = surface.top + (15 + 2) * cell;
    expect(
      raisedBottom,
      closeTo(
        tester
                .getRect(find.byKey(const Key('mining-depth-disc-motherlode')))
                .bottom +
            8,
        1,
      ),
      reason: 'left seam bottom must sit 8dp below the discs',
    );
    final seamHp = find.byKey(const Key('mining-deposit-hp-0-15-2'));
    expect(seamHp, findsOneWidget);
    final hp = tester.getRect(seamHp);
    final seamCell = surface.width / MiningContentRegistry.mineGridWidth;
    final seamFootprint = Rect.fromLTWH(
      surface.left,
      surface.top + 15 * seamCell,
      2 * seamCell,
      2 * seamCell,
    );
    expect(
      seamFootprint.inflate(.01).contains(hp.topLeft) &&
          seamFootprint.inflate(.01).contains(hp.bottomRight),
      isTrue,
      reason: 'left seam HP $hp must stay inside $seamFootprint',
    );
    for (final band in MiningBand.values) {
      final disc = tester.getRect(
        find.byKey(Key('mining-depth-disc-${band.name}')),
      );
      expect(
        hp.overlaps(disc),
        isFalse,
        reason: 'left seam HP $hp overlaps $disc at the 8dp offset',
      );
    }
    await check();
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'keeps a staffed dry compact pocket clear of the 590x390 marker row',
    (tester) async {
      final site = _content.site(MiningSiteId.landingBasin);
      final pocket = site.deposits.firstWhere(
        (deposit) => deposit.size == 1 && deposit.x == 2,
      );
      final pocketIndex = site.deposits.indexOf(pocket);
      const rigCell = MiningGridCell(2, 21);
      final state = _stateWith(
        landing: _progress(
          mines: _mineStates(
            {pocketIndex: 0},
            refillAtUtc: _start.add(const Duration(hours: 1)),
            exhausted: {0, 1},
          ),
          rigs: const [MiningRigPlacement(tier: RigTier.t1, cell: rigCell)],
        ),
      );
      await _pumpMineSite(
        tester,
        size: const Size(590, 390),
        freshMount: true,
        view: _siteView(state),
        dock: _dockView(state),
      );
      final position = _scrollPosition(tester);
      // Scroll until the pocket top sits 2dp below the painted marker tops:
      // its bottom dry readout then reaches the horizontal disc row, while
      // the only legal rig occupies the row below the pocket.
      final surface = tester.getRect(
        find.byKey(const Key('mining-grid-surface')),
      );
      final cell = surface.width / MiningContentRegistry.mineGridWidth;
      final disc = tester.getRect(
        find.byKey(const Key('mining-depth-disc-motherlode')),
      );
      final pocketTop = surface.top + pocket.y * cell;
      position.jumpTo(
        (position.pixels + pocketTop - (disc.top + 2))
            .clamp(position.minScrollExtent, position.maxScrollExtent)
            .toDouble(),
      );
      await tester.pump();
      final pocketRect = tester.getRect(
        find.byKey(Key('mining-deposit-chrome-${pocket.x}-${pocket.y}-1')),
      );
      expect(
        pocketRect.top,
        closeTo(
          tester
                  .getRect(
                    find.byKey(const Key('mining-depth-disc-motherlode')),
                  )
                  .top +
              2,
          1,
        ),
        reason: 'pocket top must sit 2dp below the painted marker row',
      );
      final hpKey = Key('mining-deposit-hp-${pocket.x}-${pocket.y}-1');
      final hp = tester.getRect(find.byKey(hpKey));
      expect(
        find.byKey(Key('mining-deposit-refill-${pocket.x}-${pocket.y}-1')),
        findsOneWidget,
      );
      for (final band in MiningBand.values) {
        final marker = tester.getRect(
          find.byKey(Key('mining-depth-disc-${band.name}')),
        );
        expect(
          hp.overlaps(marker),
          isFalse,
          reason: 'staffed dry HP $hp overlaps $marker',
        );
      }
      // The dry block slides into the empty row above, bounded by that row,
      // instead of clipping the discs or landing on the occupied row below.
      final rowAbove = Rect.fromLTWH(
        pocketRect.left,
        pocketRect.top - cell,
        pocketRect.width,
        cell,
      );
      expect(
        rowAbove.inflate(.01).contains(hp.topLeft) &&
            rowAbove.inflate(.01).contains(hp.bottomRight),
        isTrue,
        reason: 'staffed dry HP $hp must stay inside $rowAbove',
      );
      for (final key in [
        Key('mining-rig-chip-${rigCell.x}-${rigCell.y}'),
        Key('mining-rig-idle-${rigCell.x}-${rigCell.y}'),
      ]) {
        if (!tester.any(find.byKey(key))) continue;
        final chrome = tester.getRect(find.byKey(key));
        expect(
          hp.overlaps(chrome),
          isFalse,
          reason: 'staffed dry HP $hp overlaps $key $chrome',
        );
      }
      _expectSlotLabelsSafe(
        tester,
        view: _siteView(state),
        size: const Size(590, 390),
        content: _content,
        allowHitOverlap: true,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('keeps a long band heading clear of the Sell value', (
    tester,
  ) async {
    final state = _stateWith(landing: _progress(mines: _seamsHistory));
    await _pumpMineSite(
      tester,
      size: const Size(874, 402),
      view: _siteView(state),
      dock: _dockView(state),
    );
    await tester.pump();
    const heading = 'POCKETS ×1 ore · 1 rig each';
    final pockets = tester.getRect(find.text(heading));
    final sell = _sellControlRect(tester);
    expect(
      pockets.overlaps(sell),
      isFalse,
      reason: 'band heading $pockets must clear Sell $sell',
    );
    // The landscape free area right of the Sell is wider than the left strip,
    // so the heading moves there and keeps its authored size instead of
    // shrinking into a 90px sliver.
    expect(
      pockets.left,
      greaterThanOrEqualTo(sell.right - .01),
      reason: 'heading $pockets must sit right of Sell $sell',
    );
    final seams = tester.getRect(find.text('SEAMS ×2 ore · 2 rigs each'));
    expect(
      pockets.height,
      closeTo(seams.height, .5),
      reason:
          'heading ${pockets.height} must keep the full '
          '${seams.height} line height',
    );
  });

  testWidgets('1920x1080 +0 heading keeps a non-negative Sell inset', (
    tester,
  ) async {
    final state = _stateWith(landing: _progress(mines: _seamsHistory));
    await _pumpMineSite(
      tester,
      size: const Size(1920, 1080),
      view: _siteView(state),
      dock: _dockView(state),
    );
    expect(tester.takeException(), isNull);
    final sell = _sellControlRect(tester);
    final viewport = Offset.zero & const Size(1920, 1080);
    for (final label in const [
      'POCKETS ×1 ore · 1 rig each',
      'SEAMS ×2 ore · 2 rigs each',
      'LODES ×3 ore · 3 rigs each',
      'MOTHERLODE ×4 ore · never runs dry',
    ]) {
      final finder = find.text(label);
      if (!tester.any(finder)) continue;
      final rect = tester.getRect(finder);
      if (!rect.overlaps(viewport)) continue;
      expect(
        rect.overlaps(sell),
        isFalse,
        reason: 'wide heading $rect overlaps actual Sell $sell',
      );
    }
  });

  testWidgets('2.5x portrait heading keeps clear of the actual Sell', (
    tester,
  ) async {
    final state = _stateWith(landing: _progress(mines: _seamsHistory));
    // Fixed-size chrome overflows at 2.5x are covered elsewhere; this test
    // isolates the band-heading/Sell relation without hiding map failures.
    swallowOnlyFixedChromeOverflows();
    await _pumpMineSite(
      tester,
      size: const Size(360, 640),
      textScale: 2.5,
      view: _siteView(state),
      dock: _dockView(state),
    );
    final viewport = Offset.zero & const Size(360, 640);
    const labels = [
      'POCKETS ×1 ore · 1 rig each',
      'SEAMS ×2 ore · 2 rigs each',
      'LODES ×3 ore · 3 rigs each',
      'MOTHERLODE ×4 ore · never runs dry',
    ];
    Future<void> check() async {
      final sell = _sellControlRect(tester);
      for (final label in labels) {
        final finder = find.text(label);
        if (!tester.any(finder)) continue;
        final rect = tester.getRect(finder);
        if (!rect.overlaps(viewport)) continue;
        expect(
          rect.overlaps(sell),
          isFalse,
          reason: '2.5x heading $rect overlaps actual Sell $sell',
        );
      }
    }

    await check();
    final position = _scrollPosition(tester);
    for (var offset = 0.0; offset <= position.maxScrollExtent; offset += 24) {
      position.jumpTo(offset);
      await tester.pump();
      await check();
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('bold-text Sell measurement keeps the band heading clear', (
    tester,
  ) async {
    final state = _stateWith(
      landing: _progress(
        mines: _seamsHistory,
      ).copyWith(storedAmount: 249999.75),
    );
    await _pumpMineSite(
      tester,
      size: const Size(874, 402),
      boldText: true,
      view: _siteView(state),
      dock: _dockView(state),
    );
    await tester.pump();

    expect(find.text('+999,999'), findsOneWidget);
    final sell = _sellControlRect(tester);
    final heading = tester.getRect(find.text('POCKETS ×1 ore · 1 rig each'));
    expect(
      heading.overlaps(sell),
      isFalse,
      reason: 'bold-text heading $heading overlaps measured Sell $sell',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('sideways dry readout fallback rejects a rig cell', (
    tester,
  ) async {
    final site = _content.site(MiningSiteId.landingBasin);
    final pocket = site.deposits.firstWhere(
      (deposit) => deposit.size == 1 && deposit.x == 7,
    );
    final pocketIndex = site.deposits.indexOf(pocket);
    const rigCell = MiningGridCell(6, 20);
    expect(
      uniqueAdjacentDeposit(deposits: site.deposits, cell: rigCell),
      pocket,
      reason: 'the side cell must be a legal unique-adjacent rig site',
    );
    final state = _stateWith(
      landing: _progress(
        mines: _mineStates({
          pocketIndex: 0,
        }, refillAtUtc: _start.add(const Duration(hours: 1))),
        rigs: const [MiningRigPlacement(tier: RigTier.t1, cell: rigCell)],
      ),
    );
    // At 280x480 the compact rail's seams disc crosses pocket (7,20), and
    // the capped sideways escape reaches the legal rig cell (6,20).
    swallowOnlyFleetDockOverflows();
    await _pumpMineSite(
      tester,
      size: const Size(280, 480),
      textScale: 1.0,
      freshMount: true,
      view: _siteView(state),
      dock: _dockView(state),
    );
    final position = _scrollPosition(tester);
    final initialSurface = tester.getRect(
      find.byKey(const Key('mining-grid-surface')),
    );
    final initialCell =
        initialSurface.width / MiningContentRegistry.mineGridWidth;
    final initialDisc = tester.getRect(
      find.byKey(const Key('mining-depth-disc-seams')),
    );
    final initialPocketTop = initialSurface.top + pocket.y * initialCell;
    position.jumpTo(
      (position.pixels + initialPocketTop - (initialDisc.top + 2))
          .clamp(position.minScrollExtent, position.maxScrollExtent)
          .toDouble(),
    );
    await tester.pump();

    final surface = tester.getRect(
      find.byKey(const Key('mining-grid-surface')),
    );
    final cell = surface.width / MiningContentRegistry.mineGridWidth;
    final scale = cell / miningGridCellSize;
    final disc = tester.getRect(
      find.byKey(const Key('mining-depth-disc-seams')),
    );
    final footprint = tester.getRect(
      find.byKey(Key('mining-deposit-${pocket.x}-${pocket.y}-${pocket.size}')),
    );
    final inner = footprint.deflate(2 * scale);
    // Dry compact HP chrome is two 8pt lines plus its 5 scene units of
    // padding: 22.6 scene units. The pocket is aligned inside the 30dp
    // disc, so either opposite-edge preferred position crosses the disc.
    final blockHeight = 22.6 * scale;
    final preferred = Rect.fromLTWH(
      inner.left,
      inner.bottom - blockHeight,
      inner.width,
      blockHeight,
    );
    expect(
      preferred.overlaps(disc),
      isTrue,
      reason:
          'the test fixture no longer blocks the preferred HP rect '
          '$preferred with the seams disc $disc',
    );
    final insideClear = disc.left - 2 * scale - inner.left;
    expect(
      insideClear,
      lessThan(30),
      reason:
          'the inside strip must be too narrow, so production tries the '
          'sideways shift instead (measured ${insideClear}px)',
    );
    final shift = math.max(disc.left - 2 * scale - inner.right, -cell);
    final shifted = preferred.shift(Offset(shift, 0));
    final rigRect = Rect.fromLTWH(
      surface.left + rigCell.x * cell,
      surface.top + rigCell.y * cell,
      cell,
      cell,
    );
    expect(
      shifted.overlaps(rigRect),
      isTrue,
      reason:
          'the sideways fallback rect $shifted must intersect occupied '
          'legal rig cell $rigCell at $rigRect',
    );

    final hp = tester.getRect(
      find.byKey(Key('mining-deposit-hp-${pocket.x}-${pocket.y}-1')),
    );
    expect(
      hp.overlaps(rigRect),
      isFalse,
      reason: 'sideways dry HP $hp overlaps rig cell $rigCell at $rigRect',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('band labels and lock chips are non-interactive overlays', (
    tester,
  ) async {
    final state = _stateWith(landing: _progress());
    await _pumpMineSite(tester, view: _siteView(state), dock: _dockView(state));

    for (final band in MiningBand.values) {
      final label = find.byKey(Key('mining-band-label-${band.name}'));
      expect(label, findsOneWidget);
      expect(
        find.descendant(of: label, matching: find.byType(IgnorePointer)),
        findsOneWidget,
        reason: band.name,
      );
    }
    for (final band in [MiningBand.lodes, MiningBand.motherlode]) {
      final chip = find.byKey(Key('mining-band-lock-${band.name}'));
      expect(chip, findsOneWidget, reason: band.name);
      expect(
        tester
            .widget<IgnorePointer>(
              find
                  .ancestor(of: chip, matching: find.byType(IgnorePointer))
                  .first,
            )
            .ignoring,
        isTrue,
        reason: band.name,
      );
    }
  });

  testWidgets('near-square landscape window uses landscape cavern layout', (
    tester,
  ) async {
    final state = _stateWith(landing: _progress(commissioned: true));
    await _pumpMineSite(
      tester,
      size: const Size(1000, 950),
      view: _siteView(state),
      dock: _dockView(state),
    );
    // In 1000x950, cavern width (1000 - 180 = 820) is narrower than height (950),
    // but the screen orientation is landscape so the cavern must use landscape.
    expect(find.byKey(const Key('mine-site-right-rail')), findsOneWidget);
    expect(find.byKey(const Key('mine-site-toolbar')), findsOneWidget);
    expect(find.byKey(const Key('mine-site-cargo')), findsOneWidget);
    final cargoRect = tester.getRect(find.byKey(const Key('mine-site-cargo')));
    expect(cargoRect.top, 52.0);
  });

  testWidgets('BUILD forwards its displayed tier on portrait', (tester) async {
    final built = <RigTier>[];
    final state = _stateWith(cash: 200, landing: _progress(commissioned: true));
    await _pumpMineSite(
      tester,
      view: _siteView(state),
      dock: _dockView(state),
      onBuildRig: built.add,
    );

    final pill = find.byKey(const Key('fleet-dock-build'));
    expect(pill, findsOneWidget);
    expect(find.text('BUILD T4 · 200'), findsOneWidget);
    expect(
      find.bySemanticsLabel('Build a T4 rig for 200 cash.'),
      findsOneWidget,
    );
    for (final bay in DockBayId.values) {
      expect(find.byKey(ValueKey<String>(bay.name)), findsOneWidget);
    }
    expect(find.byKey(const Key('fleet-dock-spawn')), findsOneWidget);

    await tester.tap(pill);
    await tester.pump();
    expect(built, [RigTier.t4]);
  });

  testWidgets('BUILD hides below T2 or on a full dock and disables on busy', (
    tester,
  ) async {
    final state = _stateWith(cash: 25, landing: _progress(commissioned: true));
    await _pumpMineSite(tester, view: _siteView(state), dock: _dockView(state));
    expect(find.byKey(const Key('fleet-dock-build')), findsNothing);

    final full = _stateWith(cash: 1000, landing: _progress(commissioned: true))
        .copyWith(
          docks: {
            ...MiningSave.initial(nowUtc: _start).docks,
            MiningPlanetId.homeworld: const {
              DockBayId.b1: RigTier.t1,
              DockBayId.b2: RigTier.t1,
              DockBayId.b3: RigTier.t1,
              DockBayId.b4: RigTier.t1,
            },
          },
        );
    await _pumpMineSite(tester, view: _siteView(full), dock: _dockView(full));
    expect(find.byKey(const Key('fleet-dock-build')), findsNothing);

    final built = <RigTier>[];
    await _pumpMineSite(
      tester,
      view: _siteView(full, isBusy: true),
      dock: _dockView(full, isBusy: true),
      onBuildRig: built.add,
    );
    expect(find.byKey(const Key('fleet-dock-build')), findsNothing);

    final busyState = _stateWith(
      cash: 1000,
      landing: _progress(commissioned: true),
    );
    await _pumpMineSite(
      tester,
      view: _siteView(busyState, isBusy: true),
      dock: _dockView(busyState, isBusy: true),
      onBuildRig: built.add,
    );
    final pill = find.byKey(const Key('fleet-dock-build'));
    expect(pill, findsOneWidget);
    expect(find.bySemanticsLabel('Finishing previous action…'), findsWidgets);
    await tester.tap(pill, warnIfMissed: false);
    await tester.pump();
    expect(built, isEmpty);
  });

  testWidgets('BUILD stays reachable inside the landscape right rail', (
    tester,
  ) async {
    final built = <RigTier>[];
    final state = _stateWith(cash: 200, landing: _progress(commissioned: true));
    await _pumpMineSite(
      tester,
      size: const Size(874, 402),
      view: _siteView(state),
      dock: _dockView(state),
      onBuildRig: built.add,
    );

    final pill = find.byKey(const Key('fleet-dock-build'));
    expect(pill, findsOneWidget);
    expect(
      tester
          .getRect(find.byKey(const Key('mine-site-right-rail')))
          .contains(tester.getRect(pill).center),
      isTrue,
    );
    await tester.tap(pill);
    await tester.pump();
    expect(built, [RigTier.t4]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('BUILD and the dock hint fit every supported size', (
    tester,
  ) async {
    final state = _stateWith(cash: 200, landing: _progress(commissioned: true));
    for (final size in const [
      Size(360, 640),
      Size(390, 844),
      Size(430, 932),
      Size(874, 402),
    ]) {
      await _pumpMineSite(
        tester,
        size: size,
        view: _siteView(state, selectedBayId: DockBayId.b1),
        dock: _dockView(state, selectedBayId: DockBayId.b1),
      );
      expect(tester.takeException(), isNull, reason: '$size');
      expect(find.byKey(const Key('fleet-dock-build')), findsOneWidget);
      expect(find.byKey(const Key('fleet-dock-spawn')), findsOneWidget);
    }
  });

  testWidgets('keeps the selected-dock hint legible at 360 px', (tester) async {
    final state = _stateWith(cash: 200, landing: _progress(commissioned: true));
    var height = 0.0;
    for (final textScale in const [1.0, 1.3]) {
      await _pumpMineSite(
        tester,
        size: const Size(360, 640),
        view: _siteView(state, selectedBayId: DockBayId.b1),
        dock: _dockView(state, selectedBayId: DockBayId.b1),
        textScale: textScale,
      );

      final hint = find.byKey(const Key('fleet-dock-hint'));
      expect(tester.widget<Text>(hint).data, 'DEPLOY · UPGRADE · MERGE');
      final render = tester.renderObject<RenderParagraph>(hint);
      expect(
        render.text.style?.fontFamily,
        'Orbitron',
        reason: 'the hint must measure the shipped font, not the test fallback',
      );
      expect(
        render.didExceedMaxLines,
        isFalse,
        reason: 'textScale $textScale must not truncate the hint',
      );
      if (!kIsWeb) {
        final text = render.text.toPlainText();
        final lineTops = render
            .getBoxesForSelection(
              TextSelection(baseOffset: 0, extentOffset: text.length),
            )
            .map((box) => box.top)
            .toSet();
        expect(
          lineTops.length,
          1,
          reason:
              'shipped Orbitron keeps the hint on one line at 360 px '
              '(textScale $textScale)',
        );
        expect(
          render.getMaxIntrinsicWidth(double.infinity),
          closeTo(textScale == 1.0 ? 166.0935821533203 : 211.6016845703125, 4),
          reason: 'textScale $textScale must measure shipped Orbitron widths',
        );
      }
      final bounds = MatrixUtils.transformRect(
        render.getTransformTo(null),
        render.paintBounds,
      );
      expect(
        bounds.height / render.size.height,
        greaterThanOrEqualTo(.9),
        reason:
            'textScale $textScale scale factor '
            '${bounds.height / render.size.height}',
      );
      expect(
        bounds.height,
        greaterThanOrEqualTo(10),
        reason: 'textScale $textScale transformed height ${bounds.height}',
      );
      if (textScale == 1.3) {
        expect(
          bounds.height,
          greaterThan(height * 1.15),
          reason: 'textScale 1.3 height ${bounds.height} vs 1.0 height $height',
        );
      }
      height = bounds.height;
      expect(tester.takeException(), isNull, reason: 'textScale $textScale');
    }
  });

  testWidgets('BUILD exposes a semantic tap action that forwards its tier', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    final built = <RigTier>[];
    final state = _stateWith(cash: 200, landing: _progress(commissioned: true));
    await _pumpMineSite(
      tester,
      view: _siteView(state),
      dock: _dockView(state),
      onBuildRig: built.add,
    );

    tester.semantics.performAction(
      find.semantics.byLabel('Build a T4 rig for 200 cash.'),
      SemanticsAction.tap,
    );
    expect(built, [RigTier.t4]);
    handle.dispose();
  });

  testWidgets('BUILD takes keyboard focus and activates its displayed tier', (
    tester,
  ) async {
    final built = <RigTier>[];
    final state = _stateWith(cash: 200, landing: _progress(commissioned: true));
    await _pumpMineSite(
      tester,
      view: _siteView(state),
      dock: _dockView(state),
      onBuildRig: built.add,
    );

    final pill = find.byKey(const Key('fleet-dock-build'));
    final focusContext = tester.element(
      find.descendant(of: pill, matching: find.byType(GestureDetector)),
    );
    final focusNode = Focus.of(focusContext);
    expect(focusNode.canRequestFocus, isTrue);
    focusNode.requestFocus();
    await tester.pump();
    expect(focusNode.hasFocus, isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(built, <RigTier>[RigTier.t4]);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pump();
    expect(built, <RigTier>[RigTier.t4, RigTier.t4]);
  });

  testWidgets('busy BUILD cannot be focused or keyboard-activated', (
    tester,
  ) async {
    final built = <RigTier>[];
    final busyState = _stateWith(
      cash: 1000,
      landing: _progress(commissioned: true),
    );
    await _pumpMineSite(
      tester,
      view: _siteView(busyState, isBusy: true),
      dock: _dockView(busyState, isBusy: true),
      onBuildRig: built.add,
    );

    final pill = find.byKey(const Key('fleet-dock-build'));
    final focusContext = tester.element(
      find.descendant(of: pill, matching: find.byType(GestureDetector)),
    );
    final focusNode = Focus.of(focusContext);
    expect(focusNode.canRequestFocus, isFalse);
    focusNode.requestFocus();
    await tester.pump();
    expect(focusNode.hasFocus, isFalse);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(built, isEmpty);
  });

  testWidgets('BUILD keeps at least a 44 px touch target at every size', (
    tester,
  ) async {
    final state = _stateWith(cash: 200, landing: _progress(commissioned: true));
    for (final size in const [
      Size(360, 640),
      Size(390, 844),
      Size(430, 932),
      Size(874, 402),
    ]) {
      await _pumpMineSite(
        tester,
        size: size,
        view: _siteView(state),
        dock: _dockView(state),
      );
      final pill = find.byKey(const Key('fleet-dock-build'));
      final target = tester.getSize(pill);
      expect(target.width, greaterThanOrEqualTo(44), reason: '$size width');
      expect(target.height, greaterThanOrEqualTo(44), reason: '$size height');
      final pillRect = tester.getRect(pill);
      final spawnRect = tester.getRect(
        find.byKey(const Key('fleet-dock-spawn')),
      );
      expect(
        pillRect.bottom,
        lessThanOrEqualTo(spawnRect.top),
        reason: '$size header position',
      );
      expect(pillRect.overlaps(spawnRect), isFalse, reason: '$size spawn');
      for (final bay in DockBayId.values) {
        final bayRect = tester.getRect(find.byKey(ValueKey<String>(bay.name)));
        expect(
          pillRect.overlaps(bayRect),
          isFalse,
          reason: '$size ${bay.name}',
        );
      }
      expect(tester.takeException(), isNull, reason: '$size');
    }
  });

  testWidgets('BUILD renders a readable unrotated header label', (
    tester,
  ) async {
    final state = _stateWith(cash: 200, landing: _progress(commissioned: true));
    for (final textScale in const [1.0, 1.3]) {
      await _pumpMineSite(
        tester,
        size: const Size(360, 640),
        view: _siteView(state),
        dock: _dockView(state),
        textScale: textScale,
      );
      final label = find.text('BUILD T4 · 200');
      expect(label, findsOneWidget, reason: 'textScale $textScale');
      expect(
        find.ancestor(of: label, matching: find.byType(RotatedBox)),
        findsNothing,
        reason: 'textScale $textScale rotation',
      );
      final render = tester.renderObject<RenderParagraph>(label);
      final bounds = MatrixUtils.transformRect(
        render.getTransformTo(null),
        render.paintBounds,
      );
      expect(
        bounds.height,
        greaterThanOrEqualTo(5),
        reason: 'textScale $textScale transformed height ${bounds.height}',
      );
      final spawnRect = tester.getRect(
        find.byKey(const Key('fleet-dock-spawn')),
      );
      expect(
        bounds.bottom,
        lessThanOrEqualTo(spawnRect.top),
        reason: 'textScale $textScale header position',
      );
      expect(tester.takeException(), isNull, reason: 'textScale $textScale');
    }

    await _pumpMineSite(
      tester,
      size: const Size(874, 402),
      view: _siteView(state),
      dock: _dockView(state),
    );
    final railLabel = find.text('BUILD T4 · 200');
    expect(railLabel, findsOneWidget);
    expect(
      find.ancestor(of: railLabel, matching: find.byType(RotatedBox)),
      findsNothing,
    );
    final railRender = tester.renderObject<RenderParagraph>(railLabel);
    final railBounds = MatrixUtils.transformRect(
      railRender.getTransformTo(null),
      railRender.paintBounds,
    );
    expect(
      railBounds.height,
      greaterThanOrEqualTo(5),
      reason: 'rail transformed height ${railBounds.height}',
    );
  });

  testWidgets(
    'E: two working finite pockets show their own HP, slots and total rate',
    (tester) async {
      final leftCell = _cellForDeposit(_leftPocket);
      final rightCell = _cellForDeposit(_rightPocket);
      final state = _stateWith(
        landing: _progress(
          storedAmount: 10,
          mines: _mineStates({_leftPocketIndex: 30, _rightPocketIndex: 40}),
          rigs: [
            MiningRigPlacement(tier: RigTier.t1, cell: leftCell),
            MiningRigPlacement(tier: RigTier.t1, cell: rightCell),
          ],
        ),
      );
      await _pumpMineSite(
        tester,
        size: const Size(390, 844),
        textScale: 1.3,
        view: _siteView(state, content: _finiteContent),
        dock: _dockView(state),
      );
      expect(tester.takeException(), isNull);

      expect(
        tester
            .widget<Text>(
              find.descendant(
                of: find.byKey(Key('mining-deposit-hp-0-20-1')),
                matching: find.byType(Text),
              ),
            )
            .data,
        '30/40',
      );
      expect(
        tester
            .widget<Text>(
              find.descendant(
                of: find.byKey(Key('mining-deposit-hp-11-20-1')),
                matching: find.byType(Text),
              ),
            )
            .data,
        '40/40',
      );
      expect(
        find.byKey(const Key('mining-deposit-hp-bar-0-20-1')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('mining-deposit-hp-bar-11-20-1')),
        findsOneWidget,
      );
      expect(
        tester
            .widget<Text>(find.byKey(const Key('mining-deposit-slots-0-20-1')))
            .data,
        '1/1',
      );
      expect(
        tester
            .widget<Text>(find.byKey(const Key('mining-deposit-slots-11-20-1')))
            .data,
        '1/1',
      );
      // An unlimited open pocket keeps real slots and no HP.
      expect(
        tester
            .widget<Text>(find.byKey(const Key('mining-deposit-slots-2-20-1')))
            .data,
        '0/1',
      );
      expect(find.byKey(const Key('mining-deposit-hp-2-20-1')), findsNothing);
      expect(find.text('0.3/s'), findsOneWidget);
      expect(find.byKey(const Key('mine-site-idle-hint')), findsNothing);
    },
  );

  testWidgets(
    'F: a dry pocket shows DRY, countdown and IDLE while the other keeps '
    'working at a reduced total rate',
    (tester) async {
      final leftCell = _cellForDeposit(_leftPocket);
      final rightCell = _cellForDeposit(_rightPocket);
      final state = _stateWith(
        landing: _progress(
          storedAmount: 10,
          mines: _mineStates({
            _leftPocketIndex: 0,
            _rightPocketIndex: 40,
          }, refillAtUtc: _start.add(const Duration(hours: 1, minutes: 5))),
          rigs: [
            MiningRigPlacement(tier: RigTier.t1, cell: leftCell),
            MiningRigPlacement(tier: RigTier.t1, cell: rightCell),
          ],
        ),
      );
      final view = _siteView(state, content: _finiteContent);
      await _pumpMineSite(
        tester,
        size: const Size(390, 844),
        textScale: 1.3,
        view: view,
        dock: _dockView(state),
      );
      expect(tester.takeException(), isNull);

      expect(find.text('1 RIG IDLE - LONG-PRESS TO MOVE'), findsOneWidget);
      expect(
        find.byKey(Key('mining-rig-idle-${leftCell.x}-${leftCell.y}')),
        findsOneWidget,
      );
      expect(
        find.byKey(Key('mining-rig-idle-${rightCell.x}-${rightCell.y}')),
        findsNothing,
      );
      expect(find.text('0/40'), findsOneWidget);
      expect(find.text('DRY 1H 05M'), findsOneWidget);
      expect(find.text('40/40'), findsOneWidget);
      expect(find.text('0.1/s'), findsOneWidget);
      expect(
        find.bySemanticsLabel(RegExp(r'Idle until the mine refills\.')),
        findsOneWidget,
      );
      expect(
        find.bySemanticsLabel(RegExp(r'Exhausted, refills in 1h 05m\.')),
        findsOneWidget,
      );
      expect(find.byKey(const Key('mine-site-sell')), findsOneWidget);

      // Selling cargo does not heal the dry mine.
      final sold = _stateWith(
        landing: _progress(
          storedAmount: 0,
          mines: _mineStates({
            _leftPocketIndex: 0,
            _rightPocketIndex: 40,
          }, refillAtUtc: _start.add(const Duration(hours: 1, minutes: 5))),
          rigs: [
            MiningRigPlacement(tier: RigTier.t1, cell: leftCell),
            MiningRigPlacement(tier: RigTier.t1, cell: rightCell),
          ],
        ),
      );
      await _pumpMineSite(
        tester,
        size: const Size(390, 844),
        view: _siteView(sold, content: _finiteContent),
        dock: _dockView(sold),
      );
      expect(find.text('0/40'), findsOneWidget);
      expect(find.text('1 RIG IDLE - LONG-PRESS TO MOVE'), findsOneWidget);
    },
  );

  testWidgets('H: refill clears the countdown and idle cues automatically', (
    tester,
  ) async {
    final leftCell = _cellForDeposit(_leftPocket);
    final rightCell = _cellForDeposit(_rightPocket);
    final dry = _stateWith(
      landing: _progress(
        mines: _mineStates({
          _leftPocketIndex: 0,
          _rightPocketIndex: 40,
        }, refillAtUtc: _start.add(const Duration(hours: 1))),
        rigs: [
          MiningRigPlacement(tier: RigTier.t1, cell: leftCell),
          MiningRigPlacement(tier: RigTier.t1, cell: rightCell),
        ],
      ),
    );
    await _pumpMineSite(
      tester,
      view: _siteView(dry, content: _finiteContent),
      dock: _dockView(dry),
    );
    expect(find.text('0/40'), findsOneWidget);
    expect(find.byKey(const Key('mine-site-idle-hint')), findsOneWidget);

    final refilled = _stateWith(
      landing: _progress(
        mines: _mineStates({_leftPocketIndex: 40, _rightPocketIndex: 40}),
        rigs: [
          MiningRigPlacement(tier: RigTier.t1, cell: leftCell),
          MiningRigPlacement(tier: RigTier.t1, cell: rightCell),
        ],
      ),
    );
    await _pumpMineSite(
      tester,
      view: _siteView(refilled, content: _finiteContent),
      dock: _dockView(refilled),
    );
    await tester.pump(const Duration(milliseconds: 125));

    expect(find.text('0/40'), findsNothing);
    expect(find.text('DRY 1H 00M'), findsNothing);
    expect(find.byKey(const Key('mine-site-idle-hint')), findsNothing);
    expect(
      find.byKey(Key('mining-rig-idle-${leftCell.x}-${leftCell.y}')),
      findsNothing,
    );
    expect(find.text('40/40'), findsNWidgets(2));
    final image = tester.widget<Image>(
      find.descendant(
        of: find.byKey(const Key('landing-basin-deposit-0-20-1')),
        matching: find.byType(Image),
      ),
    );
    expect({
      for (var frame = 1; frame <= 4; frame++)
        MiningDepositFrames.gold.idle(frame),
    }, contains((image.image as AssetImage).assetName));
  });

  for (final size in const [Size(360, 640), Size(874, 402)]) {
    testWidgets(
      'keeps the idle hint clear and edge HP tappable at ${size.width.toInt()}x'
      '${size.height.toInt()}',
      (tester) async {
        final leftCell = _cellForDeposit(_leftPocket);
        final rightCell = _cellForDeposit(_rightPocket);
        // Strict-valid fixture: under [_finiteContent] the seam/lode mines
        // are unlimited, so the open-Motherlode exhaustion history cannot
        // mark them and a commissioned site is unreachable — the site runs
        // uncommissioned with its pockets open, which is all this test
        // exercises (idle rigs on both edge pockets).
        final state = _stateWith(
          landing: _progress(
            storedAmount: 10,
            mines: _mineStates({
              _leftPocketIndex: 0,
              _rightPocketIndex: 40,
            }, refillAtUtc: _start.add(const Duration(hours: 1, minutes: 5))),
            rigs: [
              MiningRigPlacement(tier: RigTier.t1, cell: leftCell),
              MiningRigPlacement(tier: RigTier.t1, cell: rightCell),
            ],
          ),
        );
        final taps = <MiningGridCell>[];
        await _pumpMineSite(
          tester,
          size: size,
          textScale: 1.3,
          view: _siteView(state, content: _finiteContent),
          dock: _dockView(state),
          onGridCellTap: taps.add,
        );
        final hint = tester.getRect(
          find.byKey(const Key('mine-site-idle-hint')),
        );
        final cavern = tester.getRect(
          find.byKey(const Key('mine-site-cavern')),
        );
        expect(hint.left, greaterThanOrEqualTo(cavern.left));
        expect(hint.right, lessThanOrEqualTo(cavern.right + .01));
        for (final key in const [
          'mining-cash-chip',
          'mine-site-cargo',
          'mining-depth-rail',
          'mine-site-sell',
          'fleet-dock',
          'mine-site-toolbar',
          'mine-site-right-rail',
          'mining-bottom-navigation',
        ]) {
          if (!tester.any(find.byKey(Key(key)))) continue;
          final chrome = tester.getRect(find.byKey(Key(key)));
          expect(
            hint.overlaps(chrome),
            isFalse,
            reason: '$size hint $hint overlaps $key $chrome',
          );
        }

        final point = await _scrollToCell(tester, leftCell);
        taps.clear();
        await tester.tapAt(point);
        await tester.pump();
        expect(taps, orderedEquals(<MiningGridCell>[leftCell]));

        final semantics = tester.ensureSemantics();
        final rigLabel = find.semantics.byLabel(
          RegExp(
            'T1 rig at \\(${leftCell.x},${leftCell.y}\\) mining deposit '
            '\\(${_leftPocket.x},${_leftPocket.y}\\)',
          ),
        );
        expect(rigLabel, findsOneWidget);
        taps.clear();
        tester.semantics.performAction(rigLabel, SemanticsAction.tap);
        await tester.pump();
        expect(taps, orderedEquals(<MiningGridCell>[leftCell]));
        semantics.dispose();

        // The HP/countdown block stays strictly clear of every painted
        // marker (the leftmost pocket has no marker-crossing exception).
        // Containment follows the demonstrated need: where the preferred
        // in-footprint HP rectangle is clear of every marker (the
        // preferred-rect check below) the block must sit inside the padded
        // footprint alone; only where that preferred rectangle itself
        // overlaps a marker — the fallback being demonstrably necessary —
        // may it use the bounded one-cell fallback beside the footprint.
        final surface = tester.getRect(
          find.byKey(const Key('mining-grid-surface')),
        );
        final cellSize = surface.width / MiningContentRegistry.mineGridWidth;
        final depositRect = Rect.fromLTWH(
          surface.left + _leftPocket.x * cellSize,
          surface.top + _leftPocket.y * cellSize,
          cellSize,
          cellSize,
        );
        final hp = tester.getRect(
          find.byKey(const Key('mining-deposit-hp-0-20-1')),
        );
        final markers = [
          for (final band in MiningBand.values)
            tester.getRect(find.byKey(Key('mining-depth-disc-${band.name}'))),
        ];
        for (final marker in markers) {
          expect(
            hp.overlaps(marker),
            isFalse,
            reason: '$size HP $hp overlaps painted marker $marker',
          );
        }
        final pad = 2 * cellSize / miningGridCellSize;
        final paddedFootprint = depositRect.deflate(pad);
        // The one-cell fallback bound applies only where a marker overlaps
        // the painter's PREFERRED HP rectangle — the in-footprint position
        // it would take (full-width at the edge opposite the slot label,
        // scene height from _depositHpChromeHeight; the dry pocket adds the
        // DRY line) — not the whole padded footprint: a marker touching
        // only the opposite edge must not authorize displacement.
        final slotRect = tester.getRect(
          find.byKey(const Key('mining-deposit-slots-0-20-1')),
        );
        final slotAtBottom =
            paddedFootprint.bottom - slotRect.bottom <
            slotRect.top - paddedFootprint.top;
        final scale = cellSize / miningGridCellSize;
        final line = 8.0 * 1.1;
        final blockHeight = (line + 2 + 3 + line) * scale;
        final preferredHp = Rect.fromLTWH(
          paddedFootprint.left,
          slotAtBottom
              ? paddedFootprint.top
              : paddedFootprint.bottom - blockHeight,
          paddedFootprint.width,
          blockHeight,
        );
        final preferredBlocked = markers.any(preferredHp.overlaps);
        final bound = preferredBlocked
            ? paddedFootprint.inflate(cellSize)
            : paddedFootprint;
        expect(
          hp.left >= bound.left - .01 &&
              hp.right <= bound.right + .01 &&
              hp.top >= bound.top - .01 &&
              hp.bottom <= bound.bottom + .01,
          isTrue,
          reason:
              '$size HP $hp outside its ${preferredBlocked ? 'one-cell '
                        'fallback' : 'padded footprint'} bound $bound',
        );
        expect(tester.takeException(), isNull);
      },
    );
  }

  group('map chrome', () {
    const sizes = [
      (size: Size(360, 640), padding: EdgeInsets.zero),
      (size: Size(390, 844), padding: EdgeInsets.only(top: 47, bottom: 34)),
      (size: Size(874, 402), padding: EdgeInsets.only(left: 47, right: 47)),
    ];

    for (final config in sizes) {
      final size = config.size;
      final label = '${size.width.toInt()}x${size.height.toInt()}';

      for (final idle in const [false, true]) {
        testWidgets('jump buttons are one right-edge column at $label'
            '${idle ? ' with idle rigs' : ''}', (tester) async {
          final state = idle
              ? _idleBottomRowState()
              : _stateWith(landing: _progress(commissioned: true));
          await _pumpMineSite(
            tester,
            size: size,
            padding: config.padding,
            view: _siteView(state),
            dock: _dockView(state),
          );

          final buttons = [
            for (final band in MiningBand.values.reversed)
              tester.getRect(find.byKey(Key('mining-depth-rail-${band.name}'))),
          ];
          for (var i = 0; i < buttons.length; i++) {
            expect(buttons[i].width, greaterThanOrEqualTo(44 - .01));
            expect(buttons[i].height, greaterThanOrEqualTo(36 - .01));
          }
          final cargo = tester.getRect(
            find.byKey(const Key('mine-site-cargo')),
          );
          final sell = _sellControlRect(tester);
          final cavernRight = tester
              .getRect(find.byKey(const Key('mine-site-cavern')))
              .right;
          final landscape = size.height <= size.width;
          if (landscape) {
            // The landscape clear band is too short for four 36dp targets at
            // the twelve-column scale, so the compact high row runs instead:
            // one top, four independent targets, hugging the right edge.
            expect(buttons.map((rect) => rect.top).toSet(), hasLength(1));
            for (var i = 1; i < buttons.length; i++) {
              expect(buttons[i].left, greaterThan(buttons[i - 1].right));
            }
            // The below-grid row starts at the safe-area left edge.
            expect(
              buttons.first.left,
              lessThanOrEqualTo(config.padding.left + 8 + .01),
              reason: 'row starts at the safe-area edge',
            );
          } else {
            expect(buttons.map((rect) => rect.left).toSet(), hasLength(1));
            for (var i = 1; i < buttons.length; i++) {
              expect(
                buttons[i].top,
                greaterThanOrEqualTo(buttons[i - 1].bottom),
              );
            }
            expect(buttons.last.bottom, lessThanOrEqualTo(sell.top));
            expect(
              cavernRight - buttons.first.right,
              lessThanOrEqualTo(config.padding.right + 8 + .01),
              reason: 'column hugs the right edge',
            );
          }
          expect(buttons.first.top, greaterThanOrEqualTo(cargo.bottom));
          for (final button in buttons) {
            expect(button.overlaps(sell), isFalse);
            for (final chrome in _hudRects(tester)) {
              expect(button.overlaps(chrome), isFalse, reason: '$chrome');
            }
          }
        });
      }

      testWidgets('Sell never covers band heading text at $label', (
        tester,
      ) async {
        final state = _stateWith(landing: _progress());
        await _pumpMineSite(
          tester,
          size: size,
          padding: config.padding,
          view: _siteView(state),
          dock: _dockView(state),
        );
        final position = _scrollPosition(tester);
        for (var px = 0.0; px <= position.maxScrollExtent; px += 10) {
          position.jumpTo(px);
          await tester.pump();
          final sell = _sellControlRect(tester);
          for (final band in MiningBand.values) {
            final texts = find.descendant(
              of: find.byKey(Key('mining-band-label-${band.name}')),
              matching: find.byType(Text),
            );
            for (var i = 0; i < texts.evaluate().length; i++) {
              final text = tester.getRect(texts.at(i));
              expect(
                text.overlaps(sell),
                isFalse,
                reason: '${band.name} heading $text under Sell $sell at $px',
              );
            }
          }
        }
      });

      testWidgets('locked bands are dimmed and keep their unlock rule at '
          '$label', (tester) async {
        // Pockets and seams open: lodes and the Motherlode stay locked.
        final state = _stateWith(landing: _progress(mines: _seamsHistory));
        final view = _siteView(state);
        await _pumpMineSite(
          tester,
          size: size,
          padding: config.padding,
          view: view,
          dock: _dockView(state),
        );

        for (final band in MiningBand.values) {
          final open = band.footprint <= view.openBands;
          final dim = find.byKey(Key('mining-band-dim-${band.name}'));
          expect(dim, open ? findsNothing : findsOneWidget, reason: band.name);
          final rule = find.byKey(Key('mining-band-lock-${band.name}'));
          if (open) {
            expect(rule, findsNothing);
            continue;
          }
          expect(
            tester.widget<Text>(rule).data,
            view.bandLockMessage(band),
            reason: '${band.name} shows the existing band-depth rule',
          );
          // The shade starts below the heading row, so the rule stays at full
          // strength, and lets map taps through.
          final labelBox = tester.renderObject<RenderBox>(
            find.byKey(Key('mining-band-label-${band.name}')),
          );
          final dimBox = tester.renderObject<RenderBox>(dim);
          final labelBottom = labelBox.localToGlobal(
            Offset(0, labelBox.size.height),
          );
          final dimTop = dimBox.localToGlobal(Offset.zero);
          expect(dimTop.dy, closeTo(labelBottom.dy, .01));
          expect(
            find.descendant(of: dim, matching: find.byType(IgnorePointer)),
            findsWidgets,
          );
        }
      });
    }

    // Real safe areas on the smallest phone leave no room for a jump column
    // between the cargo gauge and Sell, so its compact row must clear band
    // heading text just like the column does.
    const headingConfigs = [
      (size: Size(360, 640), padding: EdgeInsets.zero, idle: false),
      (size: Size(360, 640), padding: EdgeInsets.only(top: 24), idle: false),
      (
        size: Size(360, 640),
        padding: EdgeInsets.only(top: 24, bottom: 48),
        idle: false,
      ),
      (
        size: Size(360, 640),
        padding: EdgeInsets.only(top: 24, bottom: 48),
        idle: true,
      ),
      (
        size: Size(360, 640),
        padding: EdgeInsets.only(top: 47, bottom: 34),
        idle: false,
      ),
      (
        size: Size(390, 844),
        padding: EdgeInsets.only(top: 47, bottom: 34),
        idle: false,
      ),
      (
        size: Size(874, 402),
        padding: EdgeInsets.only(left: 47, right: 47),
        idle: false,
      ),
    ];
    for (final config in headingConfigs) {
      for (final scale in const [1.0, 1.3]) {
        testWidgets(
          'band heading text stays clear of the jump buttons and Sell at '
          '${config.size} ${config.padding} x$scale'
          '${config.idle ? ' with idle rigs' : ''}',
          (tester) async {
            final state = config.idle
                ? _idleBottomRowState()
                : _stateWith(landing: _progress(commissioned: true));
            await _pumpMineSite(
              tester,
              size: config.size,
              padding: config.padding,
              view: _siteView(state),
              dock: _dockView(state),
              textScale: scale,
            );
            final buttons = [
              for (final band in MiningBand.values)
                tester.getRect(
                  find.byKey(Key('mining-depth-rail-${band.name}')),
                ),
            ];
            final position = _scrollPosition(tester);
            for (var px = 0.0; px <= position.maxScrollExtent; px += 20) {
              position.jumpTo(px);
              await tester.pump();
              final sell = _sellControlRect(tester);
              for (final band in MiningBand.values) {
                final texts = find.descendant(
                  of: find.byKey(Key('mining-band-label-${band.name}')),
                  matching: find.byType(Text),
                );
                for (var i = 0; i < texts.evaluate().length; i++) {
                  final text = tester.getRect(texts.at(i));
                  expect(
                    text.overlaps(sell),
                    isFalse,
                    reason: '${band.name} heading $text under Sell at $px',
                  );
                  for (final button in buttons) {
                    expect(
                      text.overlaps(button),
                      isFalse,
                      reason: '${band.name} heading $text under $button at $px',
                    );
                  }
                }
              }
            }
            expect(tester.takeException(), isNull);
          },
        );
      }
    }

    testWidgets(
      'a heading beside both Sell and the compact rail keeps the widest span '
      'at 480x350 with a 60dp left inset',
      (tester) async {
        final state = _stateWith(landing: _progress(commissioned: true));
        await _pumpMineSite(
          tester,
          size: const Size(480, 350),
          padding: const EdgeInsets.only(left: 60),
          view: _siteView(state),
          dock: _dockView(state),
          textScale: 1,
        );
        final buttons = [
          for (final band in MiningBand.values)
            tester.getRect(find.byKey(Key('mining-depth-rail-${band.name}'))),
        ];
        final position = _scrollPosition(tester);
        var bothRows = 0;
        for (var px = 0.0; px <= position.maxScrollExtent; px += 20) {
          position.jumpTo(px);
          await tester.pump();
          final sell = _sellControlRect(tester);
          for (final band in MiningBand.values) {
            final row = tester.getRect(
              find.byKey(Key('mining-band-label-${band.name}')),
            );
            if (!row.overlaps(sell) || !buttons.any(row.overlaps)) continue;
            bothRows++;
            final text = tester.getRect(
              find.descendant(
                of: find.byKey(Key('mining-band-label-${band.name}')),
                matching: find.byType(Text),
              ),
            );
            // Sell and the rail leave no gap here, so the free space is the
            // strip right of Sell or the one left of the rail.
            final reason = '${band.name} heading $text at $px, Sell $sell';
            expect(text.isFinite, isTrue, reason: reason);
            expect(text.width, greaterThan(60), reason: reason);
            expect(text.overlaps(sell), isFalse, reason: reason);
            for (final button in buttons) {
              expect(text.overlaps(button), isFalse, reason: '$reason $button');
            }
          }
        }
        expect(bothRows, greaterThan(0), reason: 'a row met Sell and the rail');
        expect(tester.takeException(), isNull);
      },
    );

    for (final landscape in const [false, true]) {
      testWidgets(
        'the ${landscape ? 'landscape' : 'portrait'} scrim sits under '
        'the jump buttons',
        (tester) async {
          final state = _stateWith(landing: _progress(commissioned: true));
          await _pumpMineSite(
            tester,
            size: landscape ? const Size(874, 402) : const Size(360, 640),
            view: _siteView(state),
            dock: _dockView(state),
          );

          final map = tester.widget<MiningGridMap>(find.byType(MiningGridMap));
          expect(map.scrim, isNotNull);
          final children = tester
              .widget<Stack>(find.byKey(const Key('mining-grid-map')))
              .children;
          final railIndex = children.indexWhere(
            (child) => child.key == const Key('mining-depth-rail'),
          );
          expect(railIndex, children.length - 1, reason: 'rail paints last');
          final scrim = children[railIndex - 1] as Positioned;
          expect((scrim.child as IgnorePointer).child, same(map.scrim));
        },
      );
    }
  });

  group('every legal deploy cell stays reachable by tap and drop', () {
    const configs = [
      (size: Size(360, 640), padding: EdgeInsets.zero),
      // The existing safe-area scenario.
      (size: Size(360, 640), padding: EdgeInsets.only(top: 24, bottom: 48)),
      (size: Size(390, 844), padding: EdgeInsets.only(top: 47, bottom: 34)),
      (size: Size(874, 402), padding: EdgeInsets.only(left: 47, right: 47)),
    ];

    /// Open-all-bands empty Landing Basin with a T1 waiting in dock bay b1,
    /// so every band's legal cells exist and a real drag has a dock rig.
    MiningSave openAllBandsState({List<MiningRigPlacement> rigs = const []}) {
      final initial = MiningSave.initial(nowUtc: _start);
      return initial.copyWith(
        sites: {
          ...initial.sites,
          MiningSiteId.landingBasin: _progress(
            commissioned: true,
            mines: openMotherlodeHistory(_landingDefinition),
            rigs: rigs,
          ),
        },
        docks: {
          ...initial.docks,
          MiningPlanetId.homeworld: {
            ...initial.docks[MiningPlanetId.homeworld]!,
            DockBayId.b1: RigTier.t1,
          },
        },
      );
    }

    /// Per-deposit left- and right-edge legal cells (every band type's
    /// opposite edges) plus, in portrait, every rail-covered rightmost-column
    /// cell: the real-gesture drop sweep's subset.
    Set<MiningGridCell> dropTargets(List<MiningGridCell> legal, bool portrait) {
      final byDeposit = <MiningDepositDefinition, Set<MiningGridCell>>{};
      for (final cell in legal) {
        final deposit = uniqueAdjacentDeposit(
          deposits: _landingDefinition.deposits,
          cell: cell,
        );
        if (deposit == null) continue;
        byDeposit.putIfAbsent(deposit, () => {}).add(cell);
      }
      return {
        for (final cells in byDeposit.values) ...[
          cells.reduce((a, b) => a.x <= b.x ? a : b),
          cells.reduce((a, b) => a.x >= b.x ? a : b),
        ],
        if (portrait) ...legal.where((cell) => cell.x >= 9),
      };
    }

    /// The scroll offset production's `_cellFrame` rule picks for [cell], or
    /// null when no candidate is clear. Rebuilt from rendered geometry: the
    /// full cell stays inside the scroll-padding insets and
    /// [0, maxScrollExtent]; HUD and drop-blocker rects exclude vertical
    /// overlap whenever their rect horizontally overlaps the cell; rail
    /// buttons exclude overlap only when they cover the cell's centre column.
    /// Candidates come from the blocked interval endpoints and the scroll
    /// bounds, nearest the centred frame first — no pixel scan, no private
    /// call, no second clearance rule.
    double? clearFrame(WidgetTester tester, MiningGridCell cell) {
      final map = tester.getRect(find.byKey(const Key('mining-grid-map')));
      final surface = tester.getRect(
        find.byKey(const Key('mining-grid-surface')),
      );
      final scale = surface.width / miningGridSceneWidth;
      final cellSize = miningGridCellSize * scale;
      final position = _scrollPosition(tester);
      final insets =
          tester
                  .widget<Padding>(
                    find
                        .descendant(
                          of: find.byKey(const Key('mining-grid-scroll')),
                          matching: find.byType(Padding),
                        )
                        .first,
                  )
                  .padding
              as EdgeInsets;
      Rect local(Rect screen) =>
          screen.topLeft.translate(-map.left, -map.top) & screen.size;
      final cellTop = insets.top + cell.y * cellSize;
      final left = surface.left - map.left + cell.x * cellSize;
      final centerX = left + cellSize / 2;
      final maxTarget = math.max(0.0, position.maxScrollExtent);
      final clearBottom = position.viewportDimension - insets.bottom;
      final centered = cellTop + cellSize / 2 - (insets.top + clearBottom) / 2;
      final lowest = math.max(0.0, cellTop + cellSize - clearBottom);
      final highest = math.min(maxTarget, cellTop - insets.top);
      final hitRects = [
        if (tester.any(find.byKey(const Key('mine-site-back'))))
          local(tester.getRect(find.byKey(const Key('mine-site-back')))),
        local(tester.getRect(find.byKey(const Key('mining-cash-chip')))),
        local(tester.getRect(find.byKey(const Key('mine-site-cargo')))),
        local(_sellControlRect(tester)),
      ];
      final railRects = [
        for (final band in MiningBand.values)
          local(
            tester.getRect(find.byKey(Key('mining-depth-rail-${band.name}'))),
          ),
      ];
      final blocked = <({double start, double end})>[
        for (final rect in hitRects)
          if (left < rect.right && left + cellSize > rect.left)
            (start: cellTop - rect.bottom, end: cellTop + cellSize - rect.top),
        for (final rect in railRects)
          if (rect.left <= centerX && centerX < rect.right)
            (start: cellTop - rect.bottom, end: cellTop + cellSize - rect.top),
      ];
      bool allowed(double value) =>
          value >= lowest &&
          value <= highest &&
          blocked.every((range) => value <= range.start || value >= range.end);
      final candidates = <double>{
        centered,
        lowest,
        highest,
        for (final range in blocked) ...[range.start, range.end],
      }.map((value) => value.clamp(0.0, maxTarget).toDouble()).where(allowed);
      if (candidates.isEmpty) return null;
      return candidates.reduce(
        (best, value) =>
            (value - centered).abs() < (best - centered).abs() ? value : best,
      );
    }

    for (final config in configs) {
      final label = '${config.size} ${config.padding}';
      final portrait = config.size.height >= config.size.width;

      testWidgets('keeps one uniform scene scale with vertical-only scroll '
          'at $label', (tester) async {
        await _pumpMineSite(
          tester,
          size: config.size,
          padding: config.padding,
          view: _siteView(openAllBandsState(), selectedBayId: DockBayId.b1),
          dock: _dockView(openAllBandsState(), selectedBayId: DockBayId.b1),
        );
        void expectSceneFits() {
          final map = tester.getRect(find.byKey(const Key('mining-grid-map')));
          final surface = tester.getRect(
            find.byKey(const Key('mining-grid-surface')),
          );
          final scale = math.min(1.0, map.width / miningGridSceneWidth);
          expect(surface.width, closeTo(scale * miningGridSceneWidth, .5));
          expect(surface.height, closeTo(scale * miningGridSceneHeight, .5));
          // The scene spans the map's full width (a scaled-down fit) or is
          // centred inside it (the capped landscape fit); vertically it is
          // the scroll child, so it legitimately runs past the viewport.
          expect(surface.left, greaterThanOrEqualTo(map.left - .01));
          expect(surface.right, lessThanOrEqualTo(map.right + .01));
        }

        expectSceneFits();
        final position = _scrollPosition(tester);
        expect(position.maxScrollExtent, greaterThan(0));
        // Drag from a map point clear of the chrome: the compact rail's
        // horizontal fallback row can legally cover the scroll's centre.
        Offset scrollDragPoint() {
          final map = tester.getRect(find.byKey(const Key('mining-grid-map')));
          final rail = tester.any(find.byKey(const Key('mining-depth-rail')))
              ? tester.getRect(find.byKey(const Key('mining-depth-rail')))
              : Rect.zero;
          final dock = tester.getRect(find.byKey(const Key('fleet-dock')));
          final top = rail.bottom > map.top + 8 ? rail.bottom + 8 : map.top + 8;
          return Offset(map.center.dx, (top + dock.top - 8) / 2);
        }

        // A horizontal drag over the map scrolls nothing.
        final parked = position.pixels;
        final horizontal = await tester.startGesture(scrollDragPoint());
        await tester.pump();
        await horizontal.moveBy(const Offset(-40, 0));
        await tester.pump();
        await horizontal.moveBy(const Offset(-40, 0));
        await tester.pump();
        await horizontal.up();
        await tester.pump();
        expect(position.pixels, closeTo(parked, .01));
        // A vertical drag scrolls, and the scene still fits after it.
        position.jumpTo(0);
        await tester.pump();
        final vertical = await tester.startGesture(scrollDragPoint());
        await tester.pump();
        await vertical.moveBy(const Offset(0, -60));
        await tester.pump();
        await vertical.moveBy(const Offset(0, -60));
        await tester.pump();
        await vertical.up();
        await tester.pump(const Duration(milliseconds: 400));
        expect(position.pixels, greaterThan(0));
        expectSceneFits();

        // A resize keeps the same uniform-fit rule in the orientation.
        tester.view.physicalSize = portrait
            ? const Size(390, 700)
            : const Size(430, 402);
        await tester.pump();
        expectSceneFits();
        expect(tester.takeException(), isNull);
      });

      testWidgets('a native swipe over a placed rig scrolls instead of '
          'acting at $label', (tester) async {
        const rigCell = MiningGridCell(0, 14);
        final state = openAllBandsState(
          rigs: [MiningRigPlacement(tier: RigTier.t1, cell: rigCell)],
        );
        final taps = <MiningGridCell>[];
        final lifted = <MiningRigDragSource>[];
        final dropped = <MiningGridCell>[];
        await _pumpMineSite(
          tester,
          size: config.size,
          padding: config.padding,
          view: _siteView(state, selectedBayId: DockBayId.b1),
          dock: _dockView(state, selectedBayId: DockBayId.b1),
          onGridCellTap: taps.add,
          onDragStart: (source) {
            lifted.add(source);
            return true;
          },
          onGridDrop: (_, cell) => dropped.add(cell),
        );
        final frame = clearFrame(tester, rigCell);
        expect(frame, isNotNull, reason: '$rigCell at $label');
        _scrollPosition(tester).jumpTo(frame!);
        await tester.pump();

        // A vertical swipe over the placed rig never lifts it: the map
        // scrolls under the finger and no action fires.
        final position = _scrollPosition(tester);
        final parked = position.pixels;
        final vertical = await tester.startGesture(_cellPoint(tester, rigCell));
        await tester.pump();
        await vertical.moveBy(const Offset(0, -60));
        await tester.pump();
        await vertical.moveBy(const Offset(0, -60));
        await tester.pump();
        await vertical.up();
        await tester.pump(const Duration(milliseconds: 600));
        expect(lifted, isEmpty, reason: label);
        expect(taps, isEmpty, reason: label);
        expect(dropped, isEmpty, reason: label);
        expect(position.pixels, isNot(closeTo(parked, .01)), reason: label);

        // Parked again, a horizontal swipe over the rig neither scrolls nor
        // acts.
        position.jumpTo(frame);
        await tester.pump();
        final horizontalParked = position.pixels;
        final horizontal = await tester.startGesture(
          _cellPoint(tester, rigCell),
        );
        await tester.pump();
        await horizontal.moveBy(const Offset(-60, 0));
        await tester.pump();
        await horizontal.moveBy(const Offset(-60, 0));
        await tester.pump();
        await horizontal.up();
        await tester.pump(const Duration(milliseconds: 400));
        expect(lifted, isEmpty, reason: label);
        expect(taps, isEmpty, reason: label);
        expect(dropped, isEmpty, reason: label);
        expect(position.pixels, closeTo(horizontalParked, .01), reason: label);
        expect(tester.takeException(), isNull);
      });

      testWidgets('delivers a real tap on every legal cell at a clear '
          'production frame at $label', (tester) async {
        final state = openAllBandsState();
        final taps = <MiningGridCell>[];
        final bayTaps = <DockBayId>[];
        final dropped = <MiningGridCell>[];
        await _pumpMineSite(
          tester,
          size: config.size,
          padding: config.padding,
          view: _siteView(state, selectedBayId: DockBayId.b1),
          dock: _dockView(state, selectedBayId: DockBayId.b1),
          onGridCellTap: taps.add,
          onBayTap: bayTaps.add,
          onGridDrop: (_, cell) => dropped.add(cell),
        );
        final legal = deployableMiningCells(_landingDefinition, openBands: 4);
        if (portrait) {
          // The rail-covered rightmost columns keep unique-adjacent cells of
          // every band type — the seam at (10,15), the pocket at (11,20) and
          // the lode at (9,9). The sweep below taps all of them; this pins
          // the fixture so a geometry change cannot silently drop them.
          expect(
            legal.where((cell) => cell.x == 10 || cell.x == 11),
            containsAll(const [
              MiningGridCell(10, 14),
              MiningGridCell(11, 17),
              MiningGridCell(11, 19),
              MiningGridCell(11, 21),
              MiningGridCell(10, 8),
              MiningGridCell(11, 12),
            ]),
          );
        }
        for (final cell in legal) {
          final frame = clearFrame(tester, cell);
          expect(
            frame,
            isNotNull,
            reason: '$cell has no clear frame at $label',
          );
          _scrollPosition(tester).jumpTo(frame!);
          await tester.pump();
          taps.clear();
          bayTaps.clear();
          dropped.clear();
          await tester.tapAt(_cellPoint(tester, cell));
          await tester.pump();
          expect(taps, [cell], reason: '$cell at $label');
          expect(bayTaps, isEmpty, reason: '$cell at $label');
          expect(dropped, isEmpty, reason: '$cell at $label');
        }
        expect(tester.takeException(), isNull);
      });

      testWidgets('maps real dock-rig drops onto the same clear centres at '
          '$label', (tester) async {
        final state = openAllBandsState();
        MiningRigDragSource? owner;
        final lifted = <MiningRigDragSource>[];
        final dropped = <MiningGridCell>[];
        await _pumpMineSite(
          tester,
          size: config.size,
          padding: config.padding,
          view: _siteView(state, selectedBayId: DockBayId.b1),
          dock: _dockView(state, selectedBayId: DockBayId.b1),
          resolveDragSource: (session) =>
              identical(owner?.session, session) ? owner : null,
          onDragStart: (source) {
            owner = source;
            lifted.add(source);
            return true;
          },
          onGridDrop: (_, cell) => dropped.add(cell),
        );
        final legal = deployableMiningCells(_landingDefinition, openBands: 4);
        var pointer = 200;
        for (final cell in dropTargets(legal, portrait)) {
          final frame = clearFrame(tester, cell);
          expect(frame, isNotNull, reason: '$cell at $label');
          _scrollPosition(tester).jumpTo(frame!);
          await tester.pump();
          lifted.clear();
          dropped.clear();
          final gesture = await tester.startGesture(
            tester.getCenter(find.byKey(const ValueKey<String>('b1'))),
            pointer: pointer++,
          );
          await tester.pump();
          await gesture.moveBy(const Offset(0, -20));
          await tester.pump();
          await gesture.moveTo(_cellPoint(tester, cell));
          await tester.pump();
          await gesture.up();
          await tester.pump(const Duration(milliseconds: 300));
          expect(lifted, hasLength(1), reason: '$cell at $label');
          expect(dropped, [cell], reason: '$cell at $label');
          owner = null;
        }
        expect(tester.takeException(), isNull);
      });
    }
  });

  group('find idle rigs', () {
    const configs = [
      (size: Size(360, 640), padding: EdgeInsets.zero),
      (size: Size(360, 640), padding: EdgeInsets.only(top: 24, bottom: 48)),
      (size: Size(390, 844), padding: EdgeInsets.only(top: 47, bottom: 34)),
      (size: Size(412, 915), padding: EdgeInsets.zero),
      (size: Size(874, 402), padding: EdgeInsets.only(left: 47, right: 47)),
    ];
    for (final config in configs) {
      final label = '${config.size} ${config.padding}';

      testWidgets('opens on the first idle rig above the bottom controls at '
          '$label', (tester) async {
        final state = _idleBottomRowState();
        final view = _siteView(state);
        final idle = _idleCellsInOrder(view);
        // The newest band is the lodes: the idle rigs sit rows below it.
        expect(idle.map((cell) => cell.y).toSet(), {21});
        await _pumpMineSite(
          tester,
          size: config.size,
          padding: config.padding,
          view: view,
          dock: _dockView(state),
        );

        expect(find.text(mineSiteIdleHintLabel(idle.length)), findsOneWidget);
        _expectCellClearOfChrome(tester, idle.first, reason: 'first idle rig');
        expect(tester.takeException(), isNull);
      });

      testWidgets('the idle strip scrolls to each idle rig in turn at $label', (
        tester,
      ) async {
        final state = _idleSpreadState();
        final view = _siteView(state);
        final idle = _idleCellsInOrder(view);
        expect(idle, hasLength(3));
        await _pumpMineSite(
          tester,
          size: config.size,
          padding: config.padding,
          view: view,
          dock: _dockView(state),
        );
        _expectCellClearOfChrome(tester, idle.first, reason: 'on open');

        // Each tap frames the next idle rig and wraps after the last.
        for (var tap = 1; tap <= idle.length + 1; tap++) {
          await tester.tap(find.byKey(const Key('mine-site-idle-hint')));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 400));
          _expectCellClearOfChrome(
            tester,
            idle[tap % idle.length],
            reason: 'tap $tap',
          );
        }
        expect(tester.takeException(), isNull);
      });
    }

    // The "Reach the Motherlode" goal opens a site whose rigs idle below an
    // open Motherlode. A drag never auto-scrolls, so the first idle rig and the
    // Motherlode's lowest drop row must share one clear band whenever they fit.
    final motherlodeDeposit = _landingDefinition.deposits.last;
    final motherlodeDropCell = _landingDefinition
        .perimeterCellsByDeposit[motherlodeDeposit]!
        .reduce((best, cell) => cell.y > best.y ? cell : best);
    final fixtures = [
      // The first idle rig is on a dry lode, two rows under the drop row:
      // three rows hold both, which every portrait screen but the status-bar
      // 360x640 and the landscape band (under two rows tall) can.
      (
        name: 'a lode rig',
        state: _idleLodeState(),
        fits: (Size size, EdgeInsets padding) =>
            size != const Size(874, 402) && padding.bottom != 48,
      ),
      // Seam rigs sit eight rows under it: only a tall screen holds both.
      (
        name: 'seam rigs',
        state: _idleBelowMotherlodeState(),
        fits: (Size size, EdgeInsets padding) => size == const Size(412, 915),
      ),
    ];
    for (final config in configs) {
      for (final fixture in fixtures) {
        testWidgets(
          'opens with the first idle rig and the Motherlode drop row clear '
          'when they fit (${fixture.name}) at ${config.size} ${config.padding}',
          (tester) async {
            final view = _siteView(fixture.state);
            final idle = _idleCellsInOrder(view);
            expect(view.openBands, MiningBand.values.length);
            await _pumpMineSite(
              tester,
              size: config.size,
              padding: config.padding,
              view: view,
              dock: _dockView(fixture.state),
              textScale: 1.0,
            );

            _expectCellClearOfChrome(
              tester,
              idle.first,
              reason: 'first idle rig',
            );
            if (!fixture.fits(config.size, config.padding)) return;
            _expectCellClearOfChrome(
              tester,
              motherlodeDropCell,
              reason: 'Motherlode drop row',
            );
            // Fully below the cargo gauge that closes the top HUD band.
            final hudBottom = tester
                .getRect(find.byKey(const Key('mine-site-cargo')))
                .bottom;
            expect(
              _cellRectOnScreen(tester, motherlodeDropCell).top,
              greaterThanOrEqualTo(hudBottom - .01),
            );
          },
        );
      }
    }

    testWidgets('the idle strip is a labelled button that finds rigs', (
      tester,
    ) async {
      final state = _idleSpreadState();
      final view = _siteView(state);
      final idle = _idleCellsInOrder(view);
      final handle = tester.ensureSemantics();
      await _pumpMineSite(tester, view: view, dock: _dockView(state));

      final strip = find.bySemanticsLabel(
        mineSiteIdleHintSemantics(idle.length),
      );
      expect(strip, findsOneWidget);
      final node = tester.getSemantics(strip);
      expect(node.flagsCollection.isButton, isTrue);
      expect(node.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);
      tester.semantics.tap(
        find.semantics.byLabel(mineSiteIdleHintSemantics(idle.length)),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      _expectCellClearOfChrome(tester, idle[1], reason: 'semantic tap');
      handle.dispose();
    });

    testWidgets('the compact idle strip keeps a 44dp hit region clear of the '
        'HUD', (tester) async {
      final state = _idleSpreadState();
      final view = _siteView(state);
      final idle = _idleCellsInOrder(view);
      for (final config in configs) {
        for (final scale in const [1.0, 1.3]) {
          await _pumpMineSite(
            tester,
            size: config.size,
            padding: config.padding,
            view: view,
            dock: _dockView(state),
            textScale: scale,
          );
          final reason = '${config.size} ${config.padding} x$scale';
          final hint = find.byKey(const Key('mine-site-idle-hint'));
          final hit = tester.getRect(hint);
          final strip = tester.getRect(
            find.descendant(of: hint, matching: find.byType(Material)).first,
          );
          expect(hit.height, greaterThanOrEqualTo(44), reason: reason);
          expect(hit.top, strip.top, reason: reason);
          expect(strip.height, lessThan(44), reason: 'stays compact $reason');
          for (final chrome in _hudRects(tester)) {
            expect(hit.overlaps(chrome), isFalse, reason: '$reason $chrome');
          }
        }
      }

      // A tap on the transparent padding below the visible strip finds the
      // next idle rig.
      await _pumpMineSite(tester, view: view, dock: _dockView(state));
      final hit = tester.getRect(find.byKey(const Key('mine-site-idle-hint')));
      await tester.tapAt(Offset(hit.center.dx, hit.bottom - 2));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      _expectCellClearOfChrome(tester, idle[1], reason: 'padding tap');
    });

    testWidgets('reduced motion jumps to the next idle rig', (tester) async {
      final state = _idleSpreadState();
      final view = _siteView(state);
      final idle = _idleCellsInOrder(view);
      await _pumpMineSite(
        tester,
        view: view,
        dock: _dockView(state),
        disableAnimations: true,
      );
      await tester.tap(find.byKey(const Key('mine-site-idle-hint')));
      await tester.pump();
      _expectCellClearOfChrome(tester, idle[1], reason: 'no animation');
    });

    group('a strip tap keeps a map that already shows the rig', () {
      final strip = find.byKey(const Key('mine-site-idle-hint'));
      final ring = find.byKey(const Key('mining-idle-rig-highlight'));

      Future<void> tapStrip(WidgetTester tester) async {
        await tester.tap(strip);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
      }

      testWidgets('leaves the scroll alone for every rig one screen shows', (
        tester,
      ) async {
        final state = _idleSeamEdgesState();
        final view = _siteView(state);
        final idle = _idleCellsInOrder(view);
        expect(idle, hasLength(4));
        await _pumpMineSite(
          tester,
          size: const Size(412, 915),
          view: view,
          dock: _dockView(state),
        );
        final opened = _scrollPosition(tester).pixels;
        for (final cell in idle) {
          _expectCellClearOfChrome(tester, cell, reason: 'on open');
        }

        // Each tap frames the next rig and wraps back to the first.
        for (var tap = 1; tap <= idle.length; tap++) {
          await tapStrip(tester);
          expect(_scrollPosition(tester).pixels, opened, reason: 'tap $tap');
          final target = _cellRectOnScreen(tester, idle[tap % idle.length]);
          expect(ring, findsOneWidget, reason: 'tap $tap');
          expect(tester.getRect(ring).center.dx, closeTo(target.center.dx, .5));
          expect(tester.getRect(ring).center.dy, closeTo(target.center.dy, .5));
          await tester.pump(const Duration(seconds: 1));
        }
      });

      testWidgets('still scrolls a rig that is not clear', (tester) async {
        final state = _idleSeamEdgesState();
        final view = _siteView(state);
        final idle = _idleCellsInOrder(view);
        await _pumpMineSite(
          tester,
          size: const Size(412, 915),
          view: view,
          dock: _dockView(state),
        );
        final scroll = _scrollPosition(tester);
        scroll.jumpTo(scroll.minScrollExtent);
        await tester.pump();
        final dock = tester.getRect(find.byKey(const Key('fleet-dock')));
        // The twelve-column scene almost fits this viewport: at minimum
        // scroll the rig's bottom still reaches under the dock, so it is not
        // clear and the tap must scroll.
        expect(
          _cellRectOnScreen(tester, idle[1]).bottom,
          greaterThan(dock.top),
        );

        await tapStrip(tester);

        expect(scroll.pixels, greaterThan(scroll.minScrollExtent));
        _expectCellClearOfChrome(tester, idle[1], reason: 'scrolled clear');
        expect(ring, findsOneWidget);
      });

      testWidgets('is not pushed by a rail grazing a centre-clear rig at '
          '430x730', (tester) async {
        // Twelve columns do leave a cell that overlaps the rail's hit rect
        // while keeping its centre clear: at 430dp column 10 spans
        // x=358.3-394.2, its centre is x=376.25, and the rail begins at
        // x=378. The framing's centre-only rail rule must leave the scroll
        // alone for that rig. 430x730 (not the taller 430x932) is short
        // enough that row 17 scrolls into the rail's vertical range: at
        // 932 the clamp parks row 17 below the rail band (its top ~440
        // against a rail ending ~358), so the two rects stay disjoint and
        // the graze would be horizontal-only.
        final state = _idleRailGrazeState();
        final view = _siteView(state);
        final edge = _idleCellsInOrder(view).single;
        expect(edge, const MiningGridCell(10, 17));
        await _pumpMineSite(
          tester,
          size: const Size(430, 730),
          view: view,
          dock: _dockView(state),
        );
        // Park the rig beside the rail: the cell crosses the rail's left
        // edge but its centre column stays clear, so the framing rule
        // treats the rig as clear and must not scroll.
        final rail = tester.getRect(find.byKey(const Key('mining-depth-rail')));
        final scroll = _scrollPosition(tester);
        scroll.jumpTo(
          (scroll.pixels +
                  _cellRectOnScreen(tester, edge).center.dy -
                  rail.center.dy)
              .clamp(scroll.minScrollExtent, scroll.maxScrollExtent),
        );
        await tester.pump();
        final rect = _cellRectOnScreen(tester, edge);
        expect(
          rect.overlaps(rail),
          isTrue,
          reason:
              'the rig $rect must really overlap the rail hit rect $rail '
              '(measured Rect.overlaps, not a horizontal-only graze)',
        );
        expect(
          rect.center.dx,
          lessThan(rail.left),
          reason: 'the rig centre must stay clear of the rail $rail',
        );
        final parked = scroll.pixels;

        await tapStrip(tester);

        expect(scroll.pixels, parked);
        expect(ring, findsOneWidget);
      });
    });

    group('a rig in the last column stays clear of the depth rail', () {
      for (final size in const [
        Size(360, 640),
        Size(390, 844),
        Size(412, 915),
      ]) {
        testWidgets('on open and after a strip tap at '
            '${size.width.toInt()}x${size.height.toInt()}', (tester) async {
          final state = _idleRightEdgeState();
          final view = _siteView(state);
          const edge = MiningGridCell(11, 17);
          expect(_idleCellsInOrder(view), [edge]);
          await _pumpMineSite(
            tester,
            size: size,
            view: view,
            dock: _dockView(state),
          );

          void expectClearOfRail(String when) {
            _expectCellClearOfChrome(tester, edge, reason: when);
            final rect = _cellRectOnScreen(tester, edge);
            for (final band in MiningBand.values) {
              final jump = tester.getRect(
                find.byKey(Key('mining-depth-rail-${band.name}')),
              );
              expect(
                rect.overlaps(jump),
                isFalse,
                reason: '$when: $rect sits under the ${band.name} jump $jump',
              );
            }
          }

          expectClearOfRail('on open');
          await tester.tap(find.byKey(const Key('mine-site-idle-hint')));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 400));
          expectClearOfRail('after a strip tap');
        });
      }
    });

    group('the strip rings the rig it framed', () {
      final ring = find.byKey(const Key('mining-idle-rig-highlight'));
      Rect ringRect(WidgetTester tester) => tester.getRect(ring);
      void expectRingOn(WidgetTester tester, MiningGridCell cell) {
        final expected = _cellRectOnScreen(tester, cell);
        expect(ring, findsOneWidget);
        expect(ringRect(tester).center.dx, closeTo(expected.center.dx, .5));
        expect(ringRect(tester).center.dy, closeTo(expected.center.dy, .5));
        expect(ringRect(tester).width, closeTo(expected.width, .5));
      }

      testWidgets('rings a rig that is already on screen, then lets go', (
        tester,
      ) async {
        // Two idle rigs on one row: the second tap needs no scroll at all.
        final state = _idleBelowMotherlodeState();
        final view = _siteView(state);
        final idle = _idleCellsInOrder(view);
        expect(idle[1].y, idle.first.y);
        await _pumpMineSite(tester, view: view, dock: _dockView(state));
        expect(ring, findsNothing, reason: 'opening frames without a ring');
        final before = _scrollPosition(tester).pixels;

        await tester.tap(find.byKey(const Key('mine-site-idle-hint')));
        await tester.pump();

        expect(_scrollPosition(tester).pixels, before);
        expectRingOn(tester, idle[1]);
        await tester.pump(const Duration(milliseconds: 600));
        expect(ring, findsOneWidget);
        await tester.pump(const Duration(milliseconds: 450));
        expect(ring, findsNothing);
      });

      testWidgets('rings the rig only after the map has scrolled to it', (
        tester,
      ) async {
        final state = _idleSpreadState();
        final view = _siteView(state);
        final idle = _idleCellsInOrder(view);
        await _pumpMineSite(tester, view: view, dock: _dockView(state));

        await tester.tap(find.byKey(const Key('mine-site-idle-hint')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        expect(ring, findsNothing, reason: 'still scrolling');
        await tester.pump(const Duration(milliseconds: 300));
        expectRingOn(tester, idle[1]);
        await tester.pump(const Duration(milliseconds: 1100));
        expect(ring, findsNothing);
      });

      testWidgets('rings every tap, even for a single idle rig', (
        tester,
      ) async {
        final state = _idleLodeState();
        final view = _siteView(state);
        await _pumpMineSite(tester, view: view, dock: _dockView(state));

        for (var tap = 0; tap < 2; tap++) {
          await tester.tap(find.byKey(const Key('mine-site-idle-hint')));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 300));
          expectRingOn(tester, _idleCellsInOrder(view).single);
          await tester.pump(const Duration(milliseconds: 1100));
          expect(ring, findsNothing, reason: 'tap $tap');
        }
      });

      testWidgets('a newer tap replaces the ring instead of stacking', (
        tester,
      ) async {
        final state = _idleSpreadState();
        final view = _siteView(state);
        final idle = _idleCellsInOrder(view);
        await _pumpMineSite(tester, view: view, dock: _dockView(state));

        await tester.tap(find.byKey(const Key('mine-site-idle-hint')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expectRingOn(tester, idle[1]);

        await tester.tap(find.byKey(const Key('mine-site-idle-hint')));
        await tester.pump();
        expect(ring, findsNothing, reason: 'cleared while scrolling on');
        await tester.pump(const Duration(milliseconds: 300));
        expectRingOn(tester, idle[2]);
        // The first ring's timer would end here, before this ring's own:
        // the newer tap cancels it.
        await tester.pump(const Duration(milliseconds: 750));
        expectRingOn(tester, idle[2]);
        await tester.pump(const Duration(milliseconds: 250));
        expect(ring, findsNothing);
      });

      testWidgets('a tap mid-scroll supersedes the scroll it interrupted', (
        tester,
      ) async {
        final state = _idleSpreadState();
        final view = _siteView(state);
        final idle = _idleCellsInOrder(view);
        await _pumpMineSite(tester, view: view, dock: _dockView(state));

        await tester.tap(find.byKey(const Key('mine-site-idle-hint')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        await tester.tap(find.byKey(const Key('mine-site-idle-hint')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        expect(ring, findsNothing, reason: 'the interrupted rig is not rung');
        await tester.pump(const Duration(milliseconds: 200));
        expectRingOn(tester, idle[2]);
        // Ring one never showed, so nothing of it may end this one early.
        await tester.pump(const Duration(milliseconds: 750));
        expectRingOn(tester, idle[2]);
        await tester.pump(const Duration(milliseconds: 250));
        expect(ring, findsNothing);
      });

      testWidgets('pulses in and out, or stays a still ring when reduced', (
        tester,
      ) async {
        final state = _idleBelowMotherlodeState();
        final view = _siteView(state);
        for (final reduced in const [false, true]) {
          await _pumpMineSite(
            tester,
            view: view,
            dock: _dockView(state),
            disableAnimations: reduced,
            freshMount: true,
          );
          await tester.tap(find.byKey(const Key('mine-site-idle-hint')));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 20));
          double scale() => tester
              .widget<Transform>(
                find.descendant(of: ring, matching: find.byType(Transform)),
              )
              .transform
              .getMaxScaleOnAxis();
          double opacity() => tester
              .widget<Opacity>(
                find.descendant(of: ring, matching: find.byType(Opacity)),
              )
              .opacity;
          final tween = find.descendant(
            of: ring,
            matching: find.byType(TweenAnimationBuilder<double>),
          );
          if (reduced) {
            expect(tween, findsNothing);
            for (final at in const [0, 500, 400]) {
              await tester.pump(Duration(milliseconds: at));
              expect([scale(), opacity()], [1.0, 1.0], reason: 'static ring');
            }
          } else {
            expect(tween, findsOneWidget);
            expect(scale(), greaterThan(1.4), reason: 'starts zoomed out');
            await tester.pump(const Duration(milliseconds: 500));
            expect([scale(), opacity()], [1.0, 1.0], reason: 'settled');
            await tester.pump(const Duration(milliseconds: 450));
            expect(opacity(), lessThan(.5), reason: 'fading out');
          }
          await tester.pump(const Duration(milliseconds: 200));
          expect(ring, findsNothing, reason: 'reduced $reduced');
        }
      });

      testWidgets('leaves the rig under it tappable and long-pressable', (
        tester,
      ) async {
        final state = _idleBelowMotherlodeState();
        final view = _siteView(state);
        final idle = _idleCellsInOrder(view);
        final taps = <MiningGridCell>[];
        final lifted = <MiningRigDragSource>[];
        await _pumpMineSite(
          tester,
          view: view,
          dock: _dockView(state),
          onGridCellTap: taps.add,
          onDragStart: (source) {
            lifted.add(source);
            return true;
          },
        );
        await tester.tap(find.byKey(const Key('mine-site-idle-hint')));
        await tester.pump();
        expectRingOn(tester, idle[1]);
        expect(tester.widget<IgnorePointer>(ring).ignoring, isTrue);

        await tester.tapAt(_cellPoint(tester, idle[1]));
        await tester.pump();
        expect(taps, [idle[1]]);
        final gesture = await tester.startGesture(_cellPoint(tester, idle[1]));
        await tester.pump(const Duration(milliseconds: 600));
        expect(lifted.map((source) => source.cell), [idle[1]]);
        await gesture.up();
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
      });

      testWidgets('a refresh rebuild neither drops nor restarts the ring', (
        tester,
      ) async {
        final state = _idleBelowMotherlodeState();
        final view = _siteView(state);
        final idle = _idleCellsInOrder(view);
        await _pumpMineSite(tester, view: view, dock: _dockView(state));
        await tester.tap(find.byKey(const Key('mine-site-idle-hint')));
        await tester.pump();

        await tester.pump(const Duration(milliseconds: 400));
        await _pumpMineSite(
          tester,
          view: _siteView(state),
          dock: _dockView(state),
        );
        expectRingOn(tester, idle[1]);
        await tester.pump(const Duration(milliseconds: 500));
        expectRingOn(tester, idle[1]);
        // 1.1s after the tap: a restart at the rebuild would still be up.
        await tester.pump(const Duration(milliseconds: 200));
        expect(ring, findsNothing);
      });

      testWidgets('a refresh keeps the ring only while the rig stays idle', (
        tester,
      ) async {
        final state = _idleBelowMotherlodeState();
        final rigs = state.sites[MiningSiteId.landingBasin]!.rigPlacements;
        final idle = _idleCellsInOrder(_siteView(state));
        await _pumpMineSite(
          tester,
          view: _siteView(state),
          dock: _dockView(state),
        );
        await tester.tap(find.byKey(const Key('mine-site-idle-hint')));
        await tester.pump();
        expectRingOn(tester, idle[1]);

        // A refresh that leaves the rig idle keeps the ring.
        await tester.pump(const Duration(milliseconds: 200));
        await _pumpMineSite(
          tester,
          view: _siteView(state),
          dock: _dockView(state),
        );
        expectRingOn(tester, idle[1]);

        // The same rigs on refilled mines: the rig stays in its cell but is
        // working, so a refresh must not leave the ring on it.
        final refilled = _stateWith(
          landing: _progress(
            storedAmount: 10,
            mines: _motherlodeHistory,
            rigs: rigs,
          ),
        );
        expect(_siteView(refilled).rigAt(idle[1])?.isIdle, isFalse);
        await _pumpMineSite(
          tester,
          view: _siteView(refilled),
          dock: _dockView(refilled),
        );
        expect(ring, findsNothing);
      });

      testWidgets('leaves no timer behind when the screen goes away', (
        tester,
      ) async {
        final state = _idleBelowMotherlodeState();
        await _pumpMineSite(
          tester,
          view: _siteView(state),
          dock: _dockView(state),
        );
        await tester.tap(find.byKey(const Key('mine-site-idle-hint')));
        await tester.pump();
        expect(ring, findsOneWidget);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        expect(tester.takeException(), isNull);
      });
    });

    testWidgets('a refresh tick neither moves the map nor the strip target', (
      tester,
    ) async {
      final state = _idleSpreadState();
      final view = _siteView(state);
      final idle = _idleCellsInOrder(view);
      await _pumpMineSite(tester, view: view, dock: _dockView(state));
      final scroll = _scrollPosition(tester);
      scroll.jumpTo(scroll.minScrollExtent);
      await tester.pump();

      // The shell rebuilds the screen with a fresh view every second; the
      // one-shot framing must not run again and drag the map back.
      for (var tick = 0; tick < 3; tick++) {
        await _pumpMineSite(
          tester,
          view: _siteView(state),
          dock: _dockView(state),
        );
        await tester.pump(const Duration(seconds: 1));
      }
      expect(_scrollPosition(tester).pixels, scroll.minScrollExtent);

      // The strip still continues from the rig framed on open: its next tap
      // frames the second idle rig, which sits rows away from the first.
      await tester.tap(find.byKey(const Key('mine-site-idle-hint')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      _expectCellClearOfChrome(tester, idle[1], reason: 'after the ticks');
    });

    testWidgets('a site without idle rigs still opens at its newest band', (
      tester,
    ) async {
      final state = _stateWith(
        landing: _progress(
          mines: _seamsHistory,
          rigs: [
            MiningRigPlacement(
              tier: RigTier.t1,
              cell: _cellForDeposit(_leftPocket),
            ),
          ],
        ),
      );
      await _pumpMineSite(
        tester,
        view: _siteView(state),
        dock: _dockView(state),
      );

      expect(find.byKey(const Key('mine-site-idle-hint')), findsNothing);
      // Pockets and seams are open, so the seams band frames at its header.
      final map = tester.getRect(find.byKey(const Key('mining-grid-map')));
      final label = tester.getRect(
        find.byKey(const Key('mining-band-label-seams')),
      );
      expect(label.top, lessThan(map.center.dy));
    });

    for (final size in const [Size(360, 640), Size(390, 844), Size(874, 402)]) {
      testWidgets('long-presses a bottom-row rig scrolled clear of the '
          'controls at ${size.width.toInt()}x${size.height.toInt()}', (
        tester,
      ) async {
        const bottomCell = MiningGridCell(
          7,
          MiningContentRegistry.mineGridHeight - 1,
        );
        final state = _stateWith(
          landing: _progress(
            mines: _seamsHistory,
            rigs: [MiningRigPlacement(tier: RigTier.t1, cell: bottomCell)],
          ),
        );
        final lifted = <MiningRigDragSource>[];
        await _pumpMineSite(
          tester,
          size: size,
          view: _siteView(state),
          dock: _dockView(state),
          onDragStart: (source) {
            lifted.add(source);
            return true;
          },
        );

        final scroll = _scrollPosition(tester);
        scroll.jumpTo(scroll.maxScrollExtent);
        await tester.pump();
        _expectCellClearOfChrome(tester, bottomCell, reason: 'max scroll');

        final gesture = await tester.startGesture(
          _cellPoint(tester, bottomCell),
        );
        await tester.pump(const Duration(milliseconds: 600));
        expect(lifted.map((source) => source.cell), [bottomCell]);
        await gesture.up();
        await tester.pump();
      });
    }
  });

  testWidgets('moves the placement Back clearance with the idle hint shift', (
    tester,
  ) async {
    final leftCell = _cellForDeposit(_leftPocket);
    final state = _stateWith(
      landing: _progress(
        commissioned: true,
        mines: _mineStates({
          _leftPocketIndex: 0,
        }, refillAtUtc: _start.add(const Duration(hours: 1))),
        rigs: [MiningRigPlacement(tier: RigTier.t1, cell: leftCell)],
      ),
    );
    await _pumpMineSite(
      tester,
      size: const Size(390, 640),
      view: _siteView(state, content: _finiteContent),
      dock: _dockView(state),
    );

    final back = tester.getRect(find.byKey(const Key('mine-site-back')));
    final hitRect = tester
        .widget<MiningGridMap>(find.byType(MiningGridMap))
        .upperHudHitRect;
    expect(hitRect, isNotNull);
    expect(hitRect!.top, back.top, reason: 'hit rect $hitRect Back $back');
  });

  testWidgets('portrait large text keeps the cash chip clear of Back', (
    tester,
  ) async {
    // Only fixed-chrome overflows at this accessibility scale are tolerated.
    swallowOnlyFixedChromeOverflows();
    final leftCell = _cellForDeposit(_leftPocket);
    final state = _stateWith(
      landing: _progress(
        commissioned: true,
        mines: _mineStates({
          _leftPocketIndex: 0,
        }, refillAtUtc: _start.add(const Duration(hours: 1))),
        rigs: [MiningRigPlacement(tier: RigTier.t1, cell: leftCell)],
      ),
    );
    await _pumpMineSite(
      tester,
      size: const Size(360, 640),
      textScale: 2.5,
      view: _siteView(state, content: _finiteContent),
      dock: _dockView(state),
    );

    final cash = tester.getRect(find.byKey(const Key('mining-cash-chip')));
    final back = tester.getRect(find.byKey(const Key('mine-site-back')));
    expect(cash.overlaps(back), isFalse, reason: 'cash $cash Back $back');
  });

  testWidgets('landscape HUD starts below the idle hint in a safe area', (
    tester,
  ) async {
    final leftCell = _cellForDeposit(_leftPocket);
    final state = _stateWith(
      landing: _progress(
        commissioned: true,
        mines: _mineStates({
          _leftPocketIndex: 0,
        }, refillAtUtc: _start.add(const Duration(hours: 1))),
        rigs: [MiningRigPlacement(tier: RigTier.t1, cell: leftCell)],
      ),
    );
    await _pumpMineSite(
      tester,
      size: const Size(874, 402),
      padding: const EdgeInsets.only(top: 60),
      view: _siteView(state, content: _finiteContent),
      dock: _dockView(state),
    );

    // The visible strip: its 44dp hit region may reach under the chip, which
    // paints and hit-tests above it.
    final hint = tester.getRect(
      find
          .descendant(
            of: find.byKey(const Key('mine-site-idle-hint')),
            matching: find.byType(Material),
          )
          .first,
    );
    for (final key in const ['mining-cash-chip', 'mine-site-cargo']) {
      final chrome = tester.getRect(find.byKey(Key(key)));
      expect(
        chrome.top,
        greaterThanOrEqualTo(hint.bottom),
        reason: '$key $chrome overlaps idle hint $hint',
      );
    }
  });

  testWidgets('never shows the idle hint on the unlimited build', (
    tester,
  ) async {
    final state = _stateWith(
      landing: _progress(
        commissioned: true,
        rigs: [
          MiningRigPlacement(
            tier: RigTier.t1,
            cell: _cellForDeposit(_leftPocket),
          ),
        ],
      ),
    );
    await _pumpMineSite(tester, view: _siteView(state), dock: _dockView(state));
    expect(find.byKey(const Key('mine-site-idle-hint')), findsNothing);
    expect(find.byKey(const Key('mining-rig-idle-0-19')), findsNothing);
  });

  testWidgets('a busy dock view reports the busy reason over bay legality', (
    tester,
  ) async {
    final state = MiningSave.initial(nowUtc: _start);
    final source = MiningRigDragSource(
      session: Object(),
      pointer: 1,
      tier: RigTier.t1,
      siteId: MiningSiteId.landingBasin,
      planetId: MiningPlanetId.homeworld,
      bayId: DockBayId.b1,
    );
    await _pumpMineSite(
      tester,
      view: _siteView(state, selectedBayId: DockBayId.b1),
      dock: _dockView(state, selectedBayId: DockBayId.b1),
      dragSource: source,
    );
    final hover = tester.state<MineSiteScreenState>(
      find.byType(MineSiteScreen),
    );
    hover.hoverBay(DockBayId.b2);
    expect(
      hover.dragHoverHint,
      isNull,
      reason: 'a same-tier bay merges while the live dock is idle',
    );

    // The shell republished the same live view while another mutation saves.
    await _pumpMineSite(
      tester,
      view: _siteView(state, selectedBayId: DockBayId.b1, isBusy: true),
      dock: _dockView(state, selectedBayId: DockBayId.b1, isBusy: true),
      dragSource: source,
    );

    expect(hover.hoveredBayId, DockBayId.b2);
    expect(
      hover.dragHoverHint,
      'Finishing previous action…',
      reason: 'busy matches the release rejection, not the merge reason',
    );
  });
  testWidgets('drag release copy and legal visuals come from the live view', (
    tester,
  ) async {
    final rigCell = _landingRigCells.first;
    final state = _stateWith(
      landing: _progress(
        commissioned: true,
        mines: _motherlodeHistory,
        rigs: [MiningRigPlacement(tier: RigTier.t1, cell: rigCell)],
      ),
    );
    final dockView = _siteView(state, selectedBayId: DockBayId.b1);
    final source = _screenDockSource(dockView);
    await _pumpMineSite(
      tester,
      view: dockView,
      dock: _dockView(state, selectedBayId: DockBayId.b1),
      dragSource: source,
    );
    final screen = tester.state<MineSiteScreenState>(
      find.byType(MineSiteScreen),
    );

    expect(screen.dragReleaseHint, 'RELEASE TO PLACE, UPGRADE, OR MERGE');
    expect(
      tester.widget<Text>(find.byKey(const Key('fleet-dock-hint'))).data,
      'RELEASE TO PLACE, UPGRADE, OR MERGE',
      reason: 'the existing hint row carries the steady release copy',
    );

    final freeCell = dockView.deployableCells.first;
    screen.hoverGridCell(freeCell);
    await tester.pump();
    final resource = MiningContentRegistry
        .resourceSilhouettes[dockView.definition.resource]!
        .name
        .toUpperCase();
    expect(screen.dragReleaseHint, 'RELEASE TO PLACE · MINES $resource');

    screen.hoverGridCell(rigCell);
    await tester.pump();
    expect(screen.dragReleaseHint, 'RELEASE TO UPGRADE · T1 + T1 → T2');

    screen.hoverDockBay(DockBayId.b2);
    await tester.pump();
    expect(screen.dragReleaseHint, 'RELEASE TO MERGE · T1 + T1 → T2');
    final hoveredHex = tester.widget<MiningHex>(
      find
          .ancestor(
            of: find.byKey(const ValueKey<String>('b2')),
            matching: find.byType(MiningHex),
          )
          .first,
    );
    expect(
      hoveredHex.border,
      MiningTheme.warning,
      reason: 'a dock-drag merge target is gold, not the generic hover teal',
    );
    expect(hoveredHex.fill, MiningTheme.warning.withValues(alpha: .28));

    screen.hoverDockBay(DockBayId.b1);
    expect(screen.dragReleaseHint, 'Choose two different dock bays.');

    // Blocked bays keep their copy but never take the legal hover border.
    MiningHex bayHex(DockBayId bay) => tester.widget<MiningHex>(
      find
          .ancestor(
            of: find.byKey(ValueKey<String>(bay.name)),
            matching: find.byType(MiningHex),
          )
          .first,
    );
    screen.hoverDockBay(DockBayId.b3);
    await tester.pump();
    expect(screen.dragReleaseHint, emptyBayDropHint);
    expect(bayHex(DockBayId.b3).border, isNot(MiningTheme.highlight));

    // A placed source shows the move copy, the source overlay, and the recall
    // glow on the bay strip.
    final placedView = _siteView(state, movingFrom: rigCell);
    final placedSource = _screenPlacedSource(placedView, rigCell);
    await _pumpMineSite(
      tester,
      view: placedView,
      dock: _dockView(state),
      dragSource: placedSource,
      freshMount: true,
    );
    expect(
      find.byKey(Key('mining-rig-source-${rigCell.x}-${rigCell.y}')),
      findsOneWidget,
    );
    expect(tester.widget<FleetDock>(find.byType(FleetDock)).recallGlow, isTrue);
    final glow = find.byWidgetPredicate((widget) {
      if (widget is! DecoratedBox) return false;
      final decoration = widget.decoration;
      return decoration is BoxDecoration &&
          (decoration.boxShadow?.any((shadow) => shadow.blurRadius == 12) ??
              false);
    });
    expect(
      glow,
      findsNWidgets(4),
      reason: 'only the four bays are recall targets',
    );
    for (final nonTarget in ['fleet-dock-spawn', 'fleet-dock-build']) {
      expect(
        find.ancestor(of: find.byKey(Key(nonTarget)), matching: glow),
        findsNothing,
        reason: '$nonTarget is not a recall target',
      );
    }
    final placedScreen = tester.state<MineSiteScreenState>(
      find.byType(MineSiteScreen),
    );
    expect(placedScreen.dragReleaseHint, 'RELEASE TO MOVE OR RECALL');
    placedScreen.hoverGridCell(placedView.movableCellsByRig[rigCell]!.first);
    await tester.pump();
    expect(placedScreen.dragReleaseHint, 'RELEASE TO MOVE HERE');
    placedScreen.hoverDockBay(DockBayId.b2);
    await tester.pump();
    expect(placedScreen.dragReleaseHint, 'RELEASE TO RECALL');

    // Landscape reuses the existing FLEET label, with no new row.
    await _pumpMineSite(
      tester,
      view: _siteView(state, selectedBayId: DockBayId.b1),
      dock: _dockView(state, selectedBayId: DockBayId.b1),
      dragSource: _screenDockSource(dockView),
      size: const Size(874, 402),
      freshMount: true,
    );
    expect(find.text('DRAG'), findsOneWidget);
    expect(find.text('FLEET'), findsNothing);

    // Blocked hover in landscape shows short BLOCKED in the 56dp rail instead
    // of shrinking the full sentence.
    final landscapeScreen = tester.state<MineSiteScreenState>(
      find.byType(MineSiteScreen),
    );
    landscapeScreen.hoverDockBay(DockBayId.b1);
    await tester.pump();
    expect(find.text('BLOCKED'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const Key('fleet-dock')),
        matching: find.text('Choose two different dock bays.'),
      ),
      findsNothing,
    );

    // An empty bay is neutral guidance, not a blocked target.
    landscapeScreen.hoverDockBay(DockBayId.b3);
    await tester.pump();
    expect(find.text('BLOCKED'), findsNothing);
    expect(find.text('DRAG'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const Key('fleet-dock')),
        matching: find.text(emptyBayDropHint),
      ),
      findsNothing,
    );
  });

  testWidgets('a dock bay whose rig disappears mid-drag releases its claim '
      'and active drag count', (tester) async {
    final emptyDockState = MiningSave.initial(nowUtc: _start).copyWith(
      docks: {
        for (final planet in MiningPlanetId.values)
          planet: {for (final bay in DockBayId.values) bay: null},
      },
    );
    final oneRigState = MiningSave.initial(nowUtc: _start).copyWith(
      docks: {
        for (final planet in MiningPlanetId.values)
          planet: {
            for (final bay in DockBayId.values)
              bay: bay == DockBayId.b1 ? RigTier.t1 : null,
          },
      },
    );
    MiningRigDragSource? owner;
    await _pumpMineSite(
      tester,
      view: _siteView(oneRigState),
      dock: _dockView(oneRigState),
      size: const Size(874, 402),
      resolveDragSource: (session) =>
          identical(owner?.session, session) ? owner : null,
      onDragStart: (source) {
        owner = source;
        return true;
      },
    );

    final gesture = await tester.startGesture(
      tester.getCenter(find.byKey(const ValueKey<String>('b1'))),
      pointer: 201,
    );
    await tester.pump();
    await gesture.moveBy(const Offset(-40, 0));
    await tester.pump();
    expect(owner, isNotNull);

    // Rig disappears mid-drag (unmounting its Draggable) before pointer up.
    owner = null;
    await _pumpMineSite(
      tester,
      view: _siteView(emptyDockState),
      dock: _dockView(emptyDockState),
      size: const Size(874, 402),
      resolveDragSource: (session) =>
          identical(owner?.session, session) ? owner : null,
      onDragStart: (source) {
        owner = source;
        return true;
      },
    );
    await gesture.up();
    await tester.pump();

    // A rig returned to b1 must be draggable again.
    await _pumpMineSite(
      tester,
      view: _siteView(oneRigState),
      dock: _dockView(oneRigState),
      size: const Size(874, 402),
      resolveDragSource: (session) =>
          identical(owner?.session, session) ? owner : null,
      onDragStart: (source) {
        owner = source;
        return true;
      },
    );
    final retry = await tester.startGesture(
      tester.getCenter(find.byKey(const ValueKey<String>('b1'))),
      pointer: 202,
    );
    await tester.pump();
    await retry.moveBy(const Offset(-40, 0));
    await tester.pump();
    expect(owner, isNotNull);
    expect(owner!.pointer, 202);
    expect(owner!.bayId, DockBayId.b1);
    await retry.cancel();
    await tester.pump();
  });

  testWidgets('Sell is a drop blocker only, not in hudHitKeys for rail jumps', (
    tester,
  ) async {
    final state = _stateWith(landing: _progress(stage: MiningSiteStage.built));
    await _pumpMineSite(
      tester,
      view: _siteView(state),
      dock: _dockView(state),
      size: const Size(568, 320),
    );
    final map = tester.widget<MiningGridMap>(find.byType(MiningGridMap));
    expect(map.hudHitKeys, hasLength(2));
    expect(map.dropBlockerHitKeys, hasLength(1));
  });

  testWidgets('dock-drag merge targets are gold over the hover teal; '
      'tap-only targets keep the tier colour', (tester) async {
    final state = _stateWith(
      landing: _progress(
        commissioned: true,
        mines: _motherlodeHistory,
        rigs: [
          MiningRigPlacement(tier: RigTier.t1, cell: _landingRigCells.first),
        ],
      ),
    );
    MiningHex bayHex(DockBayId bay) => tester.widget<MiningHex>(
      find
          .ancestor(
            of: find.byKey(ValueKey<String>(bay.name)),
            matching: find.byType(MiningHex),
          )
          .first,
    );

    // A tap-selected merge target keeps the shipped tier-coloured styling.
    final tapView = _siteView(state, selectedBayId: DockBayId.b1);
    await _pumpMineSite(
      tester,
      view: tapView,
      dock: _dockView(state, selectedBayId: DockBayId.b1),
    );
    expect(
      bayHex(DockBayId.b2).border,
      MiningTheme.accent.withValues(alpha: .9),
    );
    expect(
      bayHex(DockBayId.b2).fill,
      MiningTheme.accent.withValues(alpha: .28),
    );

    // The live dock drag turns every legal merge target gold, hover or not.
    final dragView = _siteView(state, selectedBayId: DockBayId.b1);
    await _pumpMineSite(
      tester,
      view: dragView,
      dock: _dockView(state, selectedBayId: DockBayId.b1),
      dragSource: _screenDockSource(dragView),
      freshMount: true,
    );
    expect(bayHex(DockBayId.b2).border, MiningTheme.warning);
    expect(
      bayHex(DockBayId.b2).fill,
      MiningTheme.warning.withValues(alpha: .28),
    );

    final screen = tester.state<MineSiteScreenState>(
      find.byType(MineSiteScreen),
    );
    screen.hoverDockBay(DockBayId.b2);
    await tester.pump();
    expect(
      bayHex(DockBayId.b2).border,
      MiningTheme.warning,
      reason: 'gold outranks the generic legal-hover border',
    );

    // A placed source is a recall, never a merge: bays stay teal.
    final placedView = _siteView(state, movingFrom: _landingRigCells.first);
    await _pumpMineSite(
      tester,
      view: placedView,
      dock: _dockView(state),
      dragSource: _screenPlacedSource(placedView, _landingRigCells.first),
      freshMount: true,
    );
    expect(bayHex(DockBayId.b2).border, isNot(MiningTheme.warning));
    expect(tester.widget<FleetDock>(find.byType(FleetDock)).recallGlow, isTrue);
  });

  testWidgets('a real release on a clipped dock bay rejects outside the '
      'measured target strip', (tester) async {
    final state = MiningSave.initial(nowUtc: _start);
    MiningRigDragSource? owner;
    final ended = <MiningRigDragSource>[];
    final dropped = <MiningGridCell>[];
    final droppedBays = <DockBayId>[];
    await _pumpMineSite(
      tester,
      view: _siteView(state),
      dock: _dockView(state),
      size: const Size(874, 220),
      resolveDragSource: (session) =>
          identical(owner?.session, session) ? owner : null,
      onDragStart: (source) {
        owner = source;
        return true;
      },
      onDragEnd: ended.add,
      onGridDrop: (_, cell) => dropped.add(cell),
      onBayDrop: (_, bay) => droppedBays.add(bay),
    );

    final dock = find.byKey(const Key('fleet-dock'));
    final scrollable = find
        .descendant(of: dock, matching: find.byType(Scrollable))
        .first;
    final position = tester.state<ScrollableState>(scrollable).position;
    expect(position.maxScrollExtent, greaterThan(127));
    position.jumpTo(0);
    await tester.pump();
    final clippedBay = tester.getRect(find.byKey(const ValueKey<String>('b1')));
    expect(
      clippedBay.top,
      lessThan(tester.getRect(scrollable).top),
      reason: 'the first bay is scrolled out of the visible target strip',
    );
    final releasePoint = Offset(clippedBay.center.dx, 1);
    expect(clippedBay.contains(releasePoint), isTrue);
    expect(tester.getRect(scrollable).top, greaterThan(releasePoint.dy));
    expect(tester.getRect(dock).contains(releasePoint), isTrue);

    final visible = tester.getCenter(find.byKey(const ValueKey<String>('b2')));
    final gesture = await tester.startGesture(visible, pointer: 111);
    await tester.pump();
    await gesture.moveBy(const Offset(-40, 0));
    await tester.pump();
    expect(owner, isNotNull);
    // The dock container's top padding is inside the target but outside the
    // scroll viewport, so this is the clipped sliver of the first bay.
    await gesture.moveTo(Offset(clippedBay.center.dx, 1));
    await tester.pump();
    await gesture.up();
    await tester.pump();

    expect(ended, isNotEmpty);
    expect(ended.every((end) => identical(end, owner)), isTrue);
    expect(dropped, isEmpty);
    expect(droppedBays, isEmpty);
  });

  testWidgets('a real release over HUD, disabled Sell, or the rail is '
      'excluded in map space', (tester) async {
    final state = _stateWith(landing: _progress(stage: MiningSiteStage.built));
    final view = _siteView(state);
    MiningRigDragSource? owner;
    final dropped = <MiningGridCell>[];
    final ended = <MiningRigDragSource>[];
    await _pumpMineSite(
      tester,
      view: view,
      dock: _dockView(state),
      resolveDragSource: (session) =>
          owner != null && identical(owner!.session, session) ? owner : null,
      onDragStart: (source) {
        owner = source;
        return true;
      },
      onDragEnd: (source) {
        ended.add(source);
        if (identical(owner?.session, source.session)) owner = null;
      },
      onGridDrop: (_, cell) => dropped.add(cell),
    );
    final bay = tester.getCenter(find.byKey(const ValueKey<String>('b1')));
    var pointer = 120;
    for (final finder in [
      find.byKey(const Key('mining-cash-chip')),
      find.byKey(const Key('mine-site-sell')),
      find.byKey(const Key('mining-depth-rail-seams')),
    ]) {
      expect(
        finder,
        findsOneWidget,
        reason: '${tester.getCenter(finder)} must be measureable',
      );
      final gesture = await tester.startGesture(bay, pointer: pointer++);
      await tester.pump();
      await gesture.moveBy(const Offset(0, -24));
      await tester.pump();
      await gesture.moveTo(tester.getCenter(finder));
      await tester.pump();
      await gesture.up();
      await tester.pump();
      expect(
        owner,
        isNull,
        reason: 'the one completion path finalized the drag',
      );
    }
    expect(dropped, isEmpty);
    expect(ended, hasLength(3));
  });

  testWidgets('a non-owner move or leave cannot clear the owner hover', (
    tester,
  ) async {
    final state = _stateWith(landing: _progress(stage: MiningSiteStage.built));
    final view = _siteView(state);
    final owner = _screenDockSource(view);
    await _pumpMineSite(
      tester,
      view: view,
      dock: _dockView(state, selectedBayId: DockBayId.b1),
      dragSource: owner,
      resolveDragSource: (session) =>
          identical(owner.session, session) ? owner : null,
    );
    final screen = tester.state<MineSiteScreenState>(
      find.byType(MineSiteScreen),
    );
    final ownerData = MiningRigDragData.dock(
      MiningRigDragBinding(pointer: owner.pointer, session: owner.session),
      DockBayId.b1,
      RigTier.t1,
    );
    final foreignData = MiningRigDragData.dock(
      MiningRigDragBinding(pointer: 9, session: Object()),
      DockBayId.b2,
      RigTier.t1,
    );
    final mapCenter = tester.getCenter(
      find.byKey(const Key('mining-grid-map')),
    );

    final grid = tester.widget<DragTarget<MiningRigDragData>>(
      find.byKey(const Key('mining-grid-drag-target')),
    );
    grid.onMove!(
      DragTargetDetails<MiningRigDragData>(data: ownerData, offset: mapCenter),
    );
    await tester.pump();
    final owned = screen.hoveredCell;
    expect(owned, isNotNull);

    // The rejected source's move and leave must not erase the owner's hover.
    grid.onMove!(
      DragTargetDetails<MiningRigDragData>(
        data: foreignData,
        offset: mapCenter + const Offset(40, 40),
      ),
    );
    await tester.pump();
    expect(screen.hoveredCell, owned, reason: 'a non-owner move');
    grid.onLeave!(foreignData);
    await tester.pump();
    expect(screen.hoveredCell, owned, reason: 'a non-owner leave');
    grid.onLeave!(ownerData);
    await tester.pump();
    expect(screen.hoveredCell, isNull);

    final dock = tester.widget<DragTarget<MiningRigDragData>>(
      find.byKey(const Key('fleet-dock-drag-target')),
    );
    dock.onMove!(
      DragTargetDetails<MiningRigDragData>(
        data: ownerData,
        offset: tester.getCenter(find.byKey(const ValueKey<String>('b2'))),
      ),
    );
    await tester.pump();
    expect(screen.hoveredBayId, DockBayId.b2);
    dock.onLeave!(foreignData);
    await tester.pump();
    expect(screen.hoveredBayId, DockBayId.b2, reason: 'a non-owner leave');
    dock.onLeave!(ownerData);
    await tester.pump();
    expect(screen.hoveredBayId, isNull);
  });

  testWidgets('mounts a bay merge reward outside the hex clip and keeps the '
      'bay tappable', (tester) async {
    final state = _stateWith(cash: 100);
    DockBayId? tapped;
    await _pumpMineSite(
      tester,
      view: _siteView(state),
      dock: _dockView(state),
      mergeReward: const MiningMergeReward(
        sequence: 1,
        tier: RigTier.t2,
        bayId: DockBayId.b2,
      ),
      onBayTap: (bay) => tapped = bay,
    );

    final reward = find.byKey(const Key('mining-merge-reward'));
    expect(reward, findsOneWidget);
    expect(find.text('T2!'), findsOneWidget);
    expect(
      tester.getCenter(reward),
      offsetMoreOrLessEquals(
        tester.getCenter(find.byKey(const ValueKey<String>('b2'))),
      ),
    );
    expect(
      find.ancestor(of: reward, matching: find.byType(MiningHex)),
      findsNothing,
      reason: 'the burst sits outside MiningHex\u2019s hex clipper',
    );
    expect(tester.widget(reward), isA<IgnorePointer>());
    expect(
      find.descendant(of: reward, matching: find.byType(ExcludeSemantics)),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: reward,
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is Image &&
              widget.image is AssetImage &&
              (widget.image as AssetImage).assetName ==
                  MiningVisuals.mergeBurst,
        ),
      ),
      findsOneWidget,
      reason: 'the reward reuses the shipped merge burst',
    );
    final burst = tester.widget<Image>(
      find.descendant(of: reward, matching: find.byType(Image)),
    );
    expect(
      burst.color,
      MiningTheme.warning,
      reason: 'the shipped burst is tinted with the game gold',
    );
    expect(burst.colorBlendMode, BlendMode.srcIn);

    await tester.tapAt(tester.getCenter(reward));
    await tester.pump();
    expect(tapped, DockBayId.b2, reason: 'the reward never swallows a tap');
  });

  testWidgets('a bay tap survives the reward expiring mid-gesture', (
    tester,
  ) async {
    final state = _stateWith(cash: 100);
    DockBayId? tapped;
    await _pumpMineSite(
      tester,
      view: _siteView(state),
      dock: _dockView(state),
      mergeReward: const MiningMergeReward(
        sequence: 1,
        tier: RigTier.t2,
        bayId: DockBayId.b2,
      ),
      onBayTap: (bay) => tapped = bay,
    );

    final gesture = await tester.startGesture(
      tester.getCenter(find.byKey(const ValueKey<String>('b2'))),
    );
    await tester.pump();

    // The shell's reward timer fires while the finger is still down; the hex
    // must keep its element (and recognizer) instead of being remounted.
    await _pumpMineSite(
      tester,
      view: _siteView(state),
      dock: _dockView(state),
      onBayTap: (bay) => tapped = bay,
    );
    expect(find.byKey(const Key('mining-merge-reward')), findsNothing);

    await gesture.up();
    await tester.pump();
    expect(tapped, DockBayId.b2, reason: 'the same hex kept the live tap');
  });

  testWidgets('mounts an upgrade reward over its placed cell without '
      'clipping or blocking the tap', (tester) async {
    final cell = _landingRigCells.first;
    final state = _stateWith(
      cash: 100,
      landing: _progress(
        commissioned: true,
        rigs: [MiningRigPlacement(tier: RigTier.t3, cell: cell)],
      ),
    );
    MiningGridCell? tapped;
    await _pumpMineSite(
      tester,
      view: _siteView(state),
      dock: _dockView(state),
      mergeReward: MiningMergeReward(sequence: 2, tier: RigTier.t4, cell: cell),
      onGridCellTap: (target) => tapped = target,
    );

    final reward = find.byKey(const Key('mining-merge-reward'));
    expect(reward, findsOneWidget);
    expect(find.text('T4!'), findsOneWidget);
    final surface = tester.getRect(
      find.byKey(const Key('mining-grid-surface')),
    );
    final size = surface.width / miningGridSceneWidth * miningGridCellSize;
    expect(
      tester.getTopLeft(reward).dx,
      closeTo(surface.left + cell.x * size, 1),
    );
    expect(
      tester.getTopLeft(reward).dy,
      closeTo(surface.top + cell.y * size, 1),
    );
    expect(
      find.ancestor(of: reward, matching: find.byType(MiningHex)),
      findsNothing,
    );

    final point = await _scrollToCell(tester, cell);
    await tester.tapAt(point);
    await tester.pump();
    expect(tapped, cell, reason: 'the reward never blocks its cell');
  });

  testWidgets('reduced motion draws the static tier label without the burst', (
    tester,
  ) async {
    final state = _stateWith(cash: 100);
    await _pumpMineSite(
      tester,
      view: _siteView(state),
      dock: _dockView(state),
      disableAnimations: true,
      mergeReward: const MiningMergeReward(
        sequence: 3,
        tier: RigTier.t5,
        bayId: DockBayId.b2,
      ),
    );

    final reward = find.byKey(const Key('mining-merge-reward'));
    expect(reward, findsOneWidget);
    expect(find.text('T5!'), findsOneWidget);
    expect(
      find.descendant(of: reward, matching: find.byType(Image)),
      findsNothing,
    );
    expect(
      find.descendant(
        of: reward,
        matching: find.byType(TweenAnimationBuilder<double>),
      ),
      findsNothing,
    );
  });
  testWidgets(
    'uses the one-pixel slot clearance for a sub-pixel-scale HP slide',
    (tester) async {
      // At 280dp the scene scale is below 1/2, so the old 2 * scale gap was
      // narrower than the one screen pixel of clearance the slot check
      // demands. The rail is parked so the only in-footprint HP position is
      // immediately below the top slot label and immediately above the
      // pockets disc; rejecting it for that sub-pixel mismatch pushes HP
      // into row 19 even though a valid placement exists.
      final state = _stateWith(landing: _progress(commissioned: true));
      await _pumpChromeMap(
        tester,
        view: _siteView(state),
        size: const Size(280, 480),
        railTop: 437.8,
        railBottom: 480,
      );
      final position = _scrollPosition(tester);
      position.jumpTo(position.maxScrollExtent);
      await tester.pump();

      final hp = tester.getRect(
        find.byKey(const Key('mining-deposit-hp-11-20-1')),
      );
      final slot = tester.getRect(
        find.byKey(const Key('mining-deposit-slots-11-20-1')),
      );
      final pocketDisc = tester.getRect(
        find.byKey(const Key('mining-depth-disc-pockets')),
      );
      final padded = _paddedDepositRect(tester, _rightPocket);
      expect(
        pocketDisc.overlaps(padded),
        isTrue,
        reason:
            'the rail must obstruct the pocket for this regression to '
            'exercise the vertical slide: disc $pocketDisc padded $padded',
      );
      expect(
        hp.left >= padded.left - .01 &&
            hp.right <= padded.right + .01 &&
            hp.top >= padded.top - .01 &&
            hp.bottom <= padded.bottom + .01,
        isTrue,
        reason:
            'HP $hp leaves the padded footprint $padded even though the '
            'slot-adjacent position is clear',
      );
      expect(
        hp.overlaps(slot.inflate(1)),
        isFalse,
        reason: 'HP $hp grazes slot label $slot',
      );
      expect(
        hp.overlaps(pocketDisc),
        isFalse,
        reason: 'HP $hp overlaps painted disc $pocketDisc',
      );
    },
  );

  testWidgets(
    'scales the marker-strip narrowing floor in the free-row fallback',
    (tester) async {
      // At 260dp the padded pocket width is only about 20 screen px. The
      // strip between the pockets disc and the right viewport edge holds
      // that full width, but the old literal 30px floor rejected it and the
      // block moved to the farther row above the deposit instead.
      final state = _stateWith(landing: _progress(commissioned: true));
      await _pumpChromeMap(
        tester,
        view: _siteView(state),
        size: const Size(260, 480),
        railTop: 435.2,
        railBottom: 480,
        railClearRight: 246.8,
        railBelowBottom: 480,
      );

      final hp = tester.getRect(
        find.byKey(const Key('mining-deposit-hp-11-20-1')),
      );
      final pocketDisc = tester.getRect(
        find.byKey(const Key('mining-depth-disc-pockets')),
      );
      final padded = _paddedDepositRect(tester, _rightPocket);
      final surface = tester.getRect(
        find.byKey(const Key('mining-grid-surface')),
      );
      expect(
        hp.width,
        closeTo(padded.width, .5),
        reason:
            'the free span should hold the full padded pocket width: '
            'hp $hp padded $padded',
      );
      expect(
        hp.left,
        closeTo(pocketDisc.right, .5),
        reason:
            'the nearest full-width placement starts flush with the '
            'painted marker edge: hp $hp disc $pocketDisc',
      );
      expect(
        hp.top,
        greaterThan(padded.bottom),
        reason:
            'the row below is nearer than the row above for bottom-edge HP: '
            'hp $hp padded $padded',
      );
      expect(
        hp.right,
        lessThanOrEqualTo(surface.right + .01),
        reason: 'HP $hp leaves the viewport surface $surface',
      );
      expect(
        hp.overlaps(pocketDisc),
        isFalse,
        reason: 'HP $hp overlaps painted disc $pocketDisc',
      );
    },
  );

  testWidgets(
    'keeps neighbouring pocket HP blocks out of the same gutter cell',
    (tester) async {
      // Three legal perimeter rigs force the row-21 fallback for the x9 and
      // x11 pockets. Both independent searches used to choose the shared
      // column-10 gutter, placing the two full-width blocks on top of each
      // other.
      const rigCells = [
        MiningGridCell(7, 21),
        MiningGridCell(9, 21),
        MiningGridCell(11, 21),
      ];
      final state = _stateWith(
        landing: _progress(
          commissioned: true,
          rigs: [
            for (final cell in rigCells)
              MiningRigPlacement(tier: RigTier.t1, cell: cell),
          ],
        ),
      );
      await _pumpChromeMap(
        tester,
        view: _siteView(state),
        size: const Size(280, 480),
        railTop: 430,
        railBottom: 480,
      );
      final position = _scrollPosition(tester);
      position.jumpTo(position.maxScrollExtent);
      await tester.pump();

      final x9 = tester.getRect(
        find.byKey(const Key('mining-deposit-hp-9-20-1')),
      );
      final x11 = tester.getRect(
        find.byKey(const Key('mining-deposit-hp-11-20-1')),
      );
      expect(
        x9.overlaps(x11),
        isFalse,
        reason: 'neighbouring HP blocks overlap: x9 $x9, x11 $x11',
      );
      final surface = tester.getRect(
        find.byKey(const Key('mining-grid-surface')),
      );
      final scale = surface.width / miningGridSceneWidth;
      final cellSize = miningGridCellSize * scale;
      final rigRects = [
        for (final cell in rigCells)
          Rect.fromLTWH(
            surface.left + cell.x * cellSize,
            surface.top + cell.y * cellSize,
            cellSize,
            cellSize,
          ),
      ];
      for (final (label, hp) in [('x9', x9), ('x11', x11)]) {
        for (final disc in _depthDiscRects(tester)) {
          expect(
            hp.overlaps(disc),
            isFalse,
            reason: '$label HP $hp overlaps painted disc $disc',
          );
        }
        for (final rig in rigRects) {
          expect(
            hp.overlaps(rig),
            isFalse,
            reason: '$label HP $hp overlaps rig cell $rig',
          );
        }
      }
    },
  );

  testWidgets(
    'keeps the marker-clear slot slide when seam HP cannot share the gap',
    (tester) async {
      // The lower alternative slide leaves the HP block overlapping the
      // seams disc by about .05 screen px, so no painted-marker-clear joint
      // placement exists here. The slot contract therefore wins and the HP
      // block uses its bounded adjacent-row fallback instead.
      final seam = _landingDefinition.deposits.firstWhere(
        (deposit) => deposit.size == 2 && deposit.x == 10 && deposit.y == 15,
      );
      final state = _stateWith(landing: _progress(commissioned: true));
      await _pumpChromeMap(
        tester,
        view: _siteView(state),
        size: const Size(390, 500),
        railTop: 283.5,
      );
      _scrollPosition(tester).jumpTo(85.5);
      await tester.pump();

      const suffix = '10-15-2';
      final hp = tester.getRect(
        find.byKey(const Key('mining-deposit-hp-$suffix')),
      );
      final slot = tester.getRect(
        find.byKey(const Key('mining-deposit-slots-$suffix')),
      );
      final padded = _paddedDepositRect(tester, seam);
      expect(
        slot.left >= padded.left - .01 &&
            slot.right <= padded.right + .01 &&
            slot.top >= padded.top - .01 &&
            slot.bottom <= padded.bottom + .01,
        isTrue,
        reason: 'slot $slot leaves the padded seam footprint $padded',
      );
      expect(
        hp.left >= padded.left - .01 && hp.right <= padded.right + .01,
        isTrue,
        reason: 'HP $hp escapes the seam footprint horizontally',
      );
      final surface = tester.getRect(
        find.byKey(const Key('mining-grid-surface')),
      );
      final cell = miningGridCellSize * surface.width / miningGridSceneWidth;
      expect(
        hp.top >= padded.bottom - .01 &&
            hp.bottom <= padded.bottom + cell + .01,
        isTrue,
        reason: 'HP $hp is not confined to the adjacent row below $padded',
      );
      for (final (label, rect) in [('HP', hp), ('slot', slot)]) {
        for (final disc in _depthDiscRects(tester)) {
          expect(
            rect.overlaps(disc),
            isFalse,
            reason: '$label $rect overlaps painted disc $disc',
          );
        }
      }
      expect(
        hp.overlaps(slot.inflate(1)),
        isFalse,
        reason: 'HP $hp grazes slot label $slot',
      );
    },
  );
}

MiningRigDragSource _screenDockSource(
  MineSiteView view, {
  DockBayId bay = DockBayId.b1,
  RigTier tier = RigTier.t1,
  int pointer = 1,
}) => MiningRigDragSource(
  session: Object(),
  pointer: pointer,
  tier: tier,
  siteId: view.siteId,
  planetId: view.planetId,
  bayId: bay,
);

MiningRigDragSource _screenPlacedSource(
  MineSiteView view,
  MiningGridCell cell, {
  int pointer = 2,
}) => MiningRigDragSource(
  session: Object(),
  pointer: pointer,
  tier: view.rigAt(cell)!.placement.tier,
  siteId: view.siteId,
  planetId: view.planetId,
  cell: cell,
);
