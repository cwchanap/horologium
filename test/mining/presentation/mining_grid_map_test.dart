import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:horologium/mining/mine_site_view.dart';
import 'package:horologium/mining/mining_content.dart';
import 'package:horologium/mining/mining_grid.dart';
import 'package:horologium/mining/mining_state.dart';
import 'package:horologium/mining/presentation/mining_drag.dart';
import 'package:horologium/mining/presentation/mining_grid_map.dart';
import 'package:horologium/mining/presentation/mining_merge_reward.dart';
import 'package:horologium/mining/presentation/mining_visuals.dart';

import '../../support/mining_grid_fixtures.dart';
import '../../support/mining_visual_frames.dart';

final _content = MiningContentRegistry.stellarMining();
final _start = DateTime.utc(2026, 8, 26, 12);

/// Landing Basin with finite authored HP on pocket 0 (the left 1x1) and lode
/// 10 (the left 3x3), so HP chrome and real drain exist without changing the
/// shipped content.
final _finiteContent = MiningContentRegistry.stellarMining(
  // Finite in every band so depth history never sits on an unlimited mine.
  maxMineHp: {
    MiningSiteId.landingBasin: {
      0: 40,
      1: 900,
      3: 40,
      5: 40,
      6: 3600,
      7: 3600,
      10: 120,
      11: 14400,
    },
  },
);

List<MineProgress> minesAt(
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

MineSiteView _view(
  MiningSiteId siteId, {
  List<MiningRigPlacement> rigs = const [],
  DockBayId? selectedBayId,
  Map<DockBayId, RigTier?>? dockBays,
  int surveying = 0,
  double storedAmount = 0,
  List<MineProgress>? mines,
  MiningContentRegistry? content,
  bool isBusy = false,
  MiningGridCell? movingFrom,
}) {
  final registry = content ?? _content;
  final initial = MiningSave.initial(nowUtc: _start);
  final state = initial.copyWith(
    technology: TechnologyLevels(surveying: surveying),
    docks: dockBays == null
        ? initial.docks
        : {
            ...initial.docks,
            MiningPlanetId.homeworld: {
              ...initial.docks[MiningPlanetId.homeworld]!,
              ...dockBays,
            },
          },
    sites: {
      ...initial.sites,
      siteId: initial.sites[siteId]!.copyWith(
        stage: MiningSiteStage.built,
        storedAmount: storedAmount,
        rigPlacements: rigs,
        mines: mines,
      ),
    },
  );
  return MineSiteView.from(
    state: state,
    content: registry,
    siteId: siteId,
    selectedBayId: selectedBayId,
    isBusy: isBusy,
    movingFrom: movingFrom,
  );
}

Finder _rigSemantics(String label, {required bool enabled}) =>
    find.byWidgetPredicate(
      (widget) =>
          widget is Semantics &&
          widget.properties.button == true &&
          widget.properties.enabled == enabled &&
          widget.properties.label != null &&
          widget.properties.label!.contains(label),
    );

Key _chipKey(MiningGridCell cell) => Key('mining-rig-chip-${cell.x}-${cell.y}');

Finder _chips() => find.byWidgetPredicate(
  (widget) =>
      widget.key is ValueKey<String> &&
      (widget.key! as ValueKey<String>).value.startsWith('mining-rig-chip-'),
);

/// Bands in map-depth order: the top row is the Motherlode.
List<MiningBand> _depthOrder() =>
    [...MiningBand.values]..sort((a, b) => a.labelRow.compareTo(b.labelRow));

/// Every rig semantics widget, regardless of label: each rig owns exactly one.
/// Deploy-cell actions also mention a rig position, so exclude them.
Finder _rigSemanticsNodes() => find.byWidgetPredicate(
  (widget) =>
      widget is Semantics &&
      widget.properties.button == true &&
      (widget.properties.label?.contains('rig at (') ?? false) &&
      !(widget.properties.label?.startsWith('Place ') ?? false),
);

String _chipLabel(WidgetTester tester, MiningGridCell cell) => tester
    .widget<Text>(
      find.descendant(
        of: find.byKey(_chipKey(cell)),
        matching: find.byType(Text),
      ),
    )
    .data!;

Color? _chipColor(WidgetTester tester, MiningGridCell cell) => tester
    .widget<Text>(
      find.descendant(
        of: find.byKey(_chipKey(cell)),
        matching: find.byType(Text),
      ),
    )
    .style
    ?.color;

Color? _chipFill(WidgetTester tester, MiningGridCell cell) =>
    (tester
                .widget<Container>(
                  find.descendant(
                    of: find.byKey(_chipKey(cell)),
                    matching: find.byType(Container),
                  ),
                )
                .decoration
            as BoxDecoration?)
        ?.color;

/// WCAG 2.0 relative-luminance contrast ratio between two opaque colors.
double _contrastRatio(Color foreground, Color background) {
  final a = foreground.computeLuminance();
  final b = background.computeLuminance();
  return a > b ? (a + .05) / (b + .05) : (b + .05) / (a + .05);
}

Future<void> _pumpMap(
  WidgetTester tester,
  MineSiteView view,
  void Function(MiningGridCell) onCellTap, {
  Size size = const Size(430, 500),
  EdgeInsets viewportInsets = EdgeInsets.zero,
  int impactSequence = 0,
  bool reducedMotion = true,
  double textScale = 1,
  double railTop = 0,
  double railBottom = double.infinity,
  double railRight = 8,
  double? railClearRight,
  double? railBelowClearRight,
  double? railBelowBottom,
  MiningMergeReward? mergeReward,
  double ancestorScale = 1,
  bool pumpAfterAttach = true,
  GlobalKey? repaintBoundaryKey,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
  Widget map = MiningGridMap(
    key: ValueKey(view.siteId),
    view: view,
    onCellTap: onCellTap,
    impactSequence: impactSequence,
    reducedMotion: reducedMotion,
    viewportInsets: viewportInsets,
    railTop: railTop,
    railBottom: railBottom,
    railRight: railRight,
    railClearRight: railClearRight,
    railBelowClearRight: railBelowClearRight,
    railBelowBottom: railBelowBottom,
    mergeReward: mergeReward,
  );
  if (repaintBoundaryKey != null) {
    map = RepaintBoundary(key: repaintBoundaryKey, child: map);
  }
  await tester.pumpWidget(
    MaterialApp(
      home: MediaQuery.withClampedTextScaling(
        minScaleFactor: textScale,
        maxScaleFactor: textScale,
        child: Transform.scale(scale: ancestorScale, child: map),
      ),
    ),
  );
  if (pumpAfterAttach) await tester.pump();
}

Rect _surfaceRect(WidgetTester tester) =>
    tester.getRect(find.byKey(const Key('mining-grid-surface')));

Rect _mapRect(WidgetTester tester) =>
    tester.getRect(find.byKey(const Key('mining-grid-map')));

double _sceneScale(WidgetTester tester) =>
    _surfaceRect(tester).width / miningGridSceneWidth;

ScrollPosition _position(WidgetTester tester) {
  final scrollable = find.descendant(
    of: find.byKey(const Key('mining-grid-scroll')),
    matching: find.byType(Scrollable),
  );
  return tester.state<ScrollableState>(scrollable.first).position;
}

Offset _cellPoint(WidgetTester tester, MiningGridCell cell) {
  final surface = _surfaceRect(tester);
  final scale = _sceneScale(tester);
  return surface.topLeft +
      Offset(
        (cell.x + .5) * miningGridCellSize * scale,
        (cell.y + .5) * miningGridCellSize * scale,
      );
}

/// Scrolls [cell] into the map's clear band, then returns its screen center.
Future<Offset> _revealCell(WidgetTester tester, MiningGridCell cell) async {
  final map = _mapRect(tester);
  final position = _position(tester);
  for (var i = 0; i < 6; i++) {
    final point = _cellPoint(tester, cell);
    if (point.dy < map.top + 12) {
      position.jumpTo(position.pixels - (map.top + 12 - point.dy));
    } else if (point.dy > map.bottom - 12) {
      position.jumpTo(position.pixels + (point.dy - (map.bottom - 12)));
    } else {
      break;
    }
    await tester.pump();
  }
  return _cellPoint(tester, cell);
}

/// Hosts one map with a locally claimed drag source, mirroring the shell's
/// ownership without the full shell.
class _DragMapHarness extends StatefulWidget {
  const _DragMapHarness({
    required this.view,
    this.onCellTap,
    this.onRigMove,
    this.onDragPointer,
    this.initialSource,
    this.hoveredCell,
    this.upperHudHitRect,
  });

  final MineSiteView view;
  final ValueChanged<MiningGridCell>? onCellTap;
  final void Function(MiningGridCell, MiningGridCell, MineSiteMoveAction)?
  onRigMove;
  final ValueChanged<Offset>? onDragPointer;
  final MiningRigDragSource? initialSource;
  final MiningGridCell? hoveredCell;
  final Rect? upperHudHitRect;

  @override
  State<_DragMapHarness> createState() => _DragMapHarnessState();
}

class _DragMapHarnessState extends State<_DragMapHarness> {
  MiningRigDragSource? source;
  MiningRigDragSource? ended;
  MiningGridCell? hovered;
  final dropped = <MiningGridCell>[];
  late MineSiteView _view;

  @override
  void initState() {
    super.initState();
    source = widget.initialSource;
    _view = widget.view;
  }

  /// Repaints with a fresh view, mirroring a shell refresh tick without
  /// replacing the drag wrapper.
  void refreshView(MineSiteView view) => setState(() => _view = view);

  void cancelDrag() => setState(() => source = null);

  MiningRigDragSource? _resolve(Object session) {
    final current = source;
    return current != null && identical(current.session, session)
        ? current
        : null;
  }

  @override
  void didUpdateWidget(covariant _DragMapHarness oldWidget) {
    super.didUpdateWidget(oldWidget);
    _view = widget.view;
    if (oldWidget.initialSource?.session != widget.initialSource?.session) {
      source = widget.initialSource;
    }
  }

  @override
  Widget build(BuildContext context) => MiningGridMap(
    view: _view,
    onCellTap: widget.onCellTap ?? (_) {},
    impactSequence: 0,
    reducedMotion: true,
    upperHudHitRect: widget.upperHudHitRect,
    dragSource: source,
    resolveDragSource: _resolve,
    hoveredCell: widget.hoveredCell ?? hovered,
    onDragStart: (next) {
      setState(() => source = next);
      return true;
    },
    onDragEnd: (ended) {
      this.ended = ended;
      if (source?.session == ended.session) setState(() => source = null);
    },
    onGridDrop: (droppedSource, cell) => dropped.add(cell),
    onDragHover: (_, cell) => setState(() => hovered = cell),
    onDragPointer: widget.onDragPointer,
    onRigMove: widget.onRigMove,
  );
}

MiningRigDragSource _dockSource(MineSiteView view, {int pointer = 1}) =>
    MiningRigDragSource(
      session: Object(),
      pointer: pointer,
      tier: RigTier.t1,
      siteId: view.siteId,
      planetId: view.planetId,
      bayId: DockBayId.b1,
    );

void main() {
  test('the shared static fixture site is not animated', () {
    expect(MiningVisuals.depositFramesFor(staticMiningSiteId), isNull);
  });

  testWidgets(
    'hosts one Landing object layer over a full-bleed scroll background',
    (tester) async {
      final taps = <MiningGridCell>[];
      await _pumpMap(tester, _view(MiningSiteId.landingBasin), taps.add);

      expect(find.byKey(const Key('mining-grid-scroll')), findsOneWidget);
      expect(find.byKey(const Key('mining-grid-surface')), findsOneWidget);
      expect(
        find.byKey(const Key('landing-basin-grid-visual-layer')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('static-mining-grid-visual-layer')),
        findsNothing,
      );
      expect(find.byKey(const Key('mining-deposit-4-2-4')), findsOneWidget);

      // The cavern tile is behind the scroll view, not inside the scene.
      final background = find.byKey(const Key('mining-grid-background'));
      expect(background, findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const Key('mining-grid-scroll')),
          matching: background,
        ),
        findsNothing,
      );
      expect(
        tester.getRect(background),
        tester.getRect(find.byKey(const Key('mining-grid-map'))),
      );

      final point = await _revealCell(tester, const MiningGridCell(0, 20));
      await tester.tapAt(point);
      await tester.pump();
      expect(taps.single, const MiningGridCell(0, 20));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('renders exactly fourteen resource images on a static site', (
    tester,
  ) async {
    final view = _view(staticMiningSiteId);
    await _pumpMap(tester, view, (_) {});

    expect(view.deposits.length, 14);
    expect(
      find.descendant(
        of: find.byKey(const Key('static-mining-grid-visual-layer')),
        matching: find.byType(Image),
      ),
      findsNWidgets(14),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('dims unsurveyed resources, keeps surveyed art full', (
    tester,
  ) async {
    final view = _view(staticMiningSiteId);
    await _pumpMap(tester, view, (_) {});

    // Granite Crater progression levels are 0,1,2,3: at Surveying 0 only the
    // pockets band is surveyed.
    Key depositNodeKey(MineSiteDepositView deposit) => Key(
      'static-deposit-${deposit.definition.x}-'
      '${deposit.definition.y}-${deposit.definition.size}',
    );
    final surveyed = view.deposits.firstWhere(
      (deposit) => bandForDeposit(deposit.definition) == MiningBand.pockets,
    );
    final locked = view.deposits.firstWhere(
      (deposit) => bandForDeposit(deposit.definition) == MiningBand.seams,
    );
    expect(surveyed.isOpen, isTrue);
    expect(locked.isOpen, isFalse);

    final surveyedImage = tester.widget<Image>(
      find.descendant(
        of: find.byKey(depositNodeKey(surveyed)),
        matching: find.byType(Image),
      ),
    );
    expect(surveyedImage.opacity, isNull);

    final lockedImage = tester.widget<Image>(
      find.descendant(
        of: find.byKey(depositNodeKey(locked)),
        matching: find.byType(Image),
      ),
    );
    expect(lockedImage.opacity, isA<AlwaysStoppedAnimation<double>>());
    expect(lockedImage.opacity!.value, .62);
    expect(tester.takeException(), isNull);
  });

  testWidgets('hosts each keyed animated layer and no static layer', (
    tester,
  ) async {
    // The loop below derives expected keys with the same siteKeyPrefix
    // production uses, so it cannot catch a prefix regression. This literal
    // key pins the contract.
    await _pumpMap(tester, _view(MiningSiteId.carbonRidge), (_) {});
    expect(
      find.byKey(const Key('carbon-ridge-grid-visual-layer')),
      findsOneWidget,
    );

    for (final id in animatedMiningSiteIds) {
      await _pumpMap(tester, _view(id), (_) {});

      expect(
        find.byKey(Key('${MiningVisuals.siteKeyPrefix(id)}-grid-visual-layer')),
        findsOneWidget,
        reason: id.name,
      );
      expect(
        find.byKey(const Key('static-mining-grid-visual-layer')),
        findsNothing,
        reason: id.name,
      );
      expect(tester.takeException(), isNull, reason: id.name);
    }
  });

  testWidgets('hosts the static object layer for non-animated sites', (
    tester,
  ) async {
    final taps = <MiningGridCell>[];
    final view = _view(staticMiningSiteId);
    await _pumpMap(tester, view, taps.add);

    expect(
      find.byKey(const Key('static-mining-grid-visual-layer')),
      findsOneWidget,
    );
    for (final id in animatedMiningSiteIds) {
      expect(
        find.byKey(Key('${MiningVisuals.siteKeyPrefix(id)}-grid-visual-layer')),
        findsNothing,
        reason: id.name,
      );
    }
    // The authored Motherlode is the 4x4 at (4,2); a literal key keeps this
    // overlay check able to fail.
    expect(find.byKey(const Key('mining-deposit-4-2-4')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('keys resource overlays by x-y-size geometry', (tester) async {
    await _pumpMap(tester, _view(MiningSiteId.landingBasin), (_) {});

    expect(find.byKey(const Key('mining-deposit-0-20-1')), findsOneWidget);
    expect(find.byKey(const Key('mining-deposit-4-2-4')), findsOneWidget);
    expect(find.byKey(const Key('mining-deposit-d1')), findsNothing);
  });

  testWidgets('tiles the cavern background instead of stretching it', (
    tester,
  ) async {
    final view = _view(staticMiningSiteId);
    await _pumpMap(tester, view, (_) {});

    final background = tester.widget<Image>(
      find.byKey(const Key('mining-grid-background')),
    );
    expect(background.fit, BoxFit.none);
    expect(background.alignment, Alignment.topLeft);
    expect(background.repeat, ImageRepeat.repeat);
  });

  testWidgets('labels every band and one chip per locked band', (tester) async {
    await _pumpMap(tester, _view(MiningSiteId.landingBasin), (_) {});

    for (final band in MiningBand.values) {
      expect(
        find.byKey(Key('mining-band-label-${band.name}')),
        findsOneWidget,
        reason: band.name,
      );
    }
    for (final (band, label) in const [
      (MiningBand.pockets, 'POCKETS ×1 ore · 1 rig each'),
      (MiningBand.seams, 'SEAMS ×2 ore · 2 rigs each'),
      (MiningBand.lodes, 'LODES ×3 ore · 3 rigs each'),
      (MiningBand.motherlode, 'MOTHERLODE ×4 ore · never runs dry'),
    ]) {
      expect(find.text(label), findsOneWidget, reason: band.name);
    }
    // A fresh Landing Basin exposes only pockets: each closed band names the
    // band that must be exhausted to open it.
    expect(
      find.text('Exhaust 2 pockets to dig deeper · 0/2'),
      findsNWidgets(3),
    );
    expect(find.text('Unlock this site first.'), findsNothing);
  });

  testWidgets('tap outside any interaction still resolves a grid cell', (
    tester,
  ) async {
    final taps = <MiningGridCell>[];
    await _pumpMap(tester, _view(MiningSiteId.landingBasin), taps.add);

    final point = await _revealCell(tester, const MiningGridCell(0, 0));
    await tester.tapAt(point);
    await tester.pump();
    expect(taps.single, const MiningGridCell(0, 0));
  });

  testWidgets('exposes the rig recall tap action to semantics', (tester) async {
    final handle = tester.ensureSemantics();
    final taps = <MiningGridCell>[];
    await _pumpMap(
      tester,
      _view(
        MiningSiteId.landingBasin,
        mines: minesAt({}, exhausted: {0, 1}),
        rigs: const [
          MiningRigPlacement(tier: RigTier.t1, cell: MiningGridCell(0, 14)),
        ],
      ),
      taps.add,
    );

    tester.semantics.performAction(
      find.semantics.byLabel(
        RegExp(r'T1 rig at \(0,14\) mining deposit \(0,15\)'),
      ),
      SemanticsAction.tap,
    );
    expect(taps.single, const MiningGridCell(0, 14));
    handle.dispose();
  });

  testWidgets('keeps a rig action bound to its rig as rigs scroll in', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    final taps = <MiningGridCell>[];
    // The lode rig was placed first, so revealing it inserts it ahead of the
    // seam rig's overlay node: without a stable key that node could be
    // reused for the newly visible rig while the seam rig stays on screen.
    await _pumpMap(
      tester,
      _view(
        MiningSiteId.landingBasin,
        rigs: const [
          MiningRigPlacement(tier: RigTier.t2, cell: MiningGridCell(0, 8)),
          MiningRigPlacement(tier: RigTier.t1, cell: MiningGridCell(0, 14)),
        ],
      ),
      taps.add,
    );

    // Only the seam rig is in view at this offset.
    _position(tester).jumpTo(550);
    await tester.pump();
    final seam = tester.getSemantics(
      _rigSemantics('rig at (0,14)', enabled: true),
    );

    // Scrolling up reveals the earlier-placed lode rig ahead of it.
    _position(tester).jumpTo(450);
    await tester.pump();
    seam.owner!.performAction(seam.id, SemanticsAction.tap);
    expect(taps.single, const MiningGridCell(0, 14));
    handle.dispose();
  });

  testWidgets('exposes a deploy action with its own cell per legal cell', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    final taps = <MiningGridCell>[];
    await _pumpMap(
      tester,
      _view(
        MiningSiteId.landingBasin,
        mines: minesAt({}, exhausted: {0, 1, 6, 7}),
        selectedBayId: DockBayId.b1,
      ),
      taps.add,
      size: const Size(430, 460),
    );

    // A legal cell in view owns its exact action; a cell scrolled out of the
    // viewport exposes none until the map scrolls it back into view. The
    // three-band fixture frames the newest open band (lodes), so the lode
    // rig (0,8) is the in-view action and the pocket rig (7,21) starts
    // offscreen.
    const offscreen = MiningGridCell(7, 21);
    final inView = find.semantics.byLabel('Place T1 rig at (0,8).');
    expect(inView, findsOneWidget);
    tester.semantics.performAction(inView, SemanticsAction.tap);
    expect(find.semantics.byLabel('Place T1 rig at (7,21).'), findsNothing);

    await _revealCell(tester, offscreen);
    await tester.pump();
    final revealed = find.semantics.byLabel('Place T1 rig at (7,21).');
    expect(revealed, findsOneWidget);
    tester.semantics.performAction(revealed, SemanticsAction.tap);
    expect(taps, const [MiningGridCell(0, 8), MiningGridCell(7, 21)]);

    // A legal but band-locked Motherlode cell has no deploy action. Scroll
    // it back into view first: the overlay omits offscreen cells whether or
    // not their band is locked.
    const locked = MiningGridCell(4, 1);
    final lockedPoint = await _revealCell(tester, locked);
    await tester.pump();
    expect(
      _mapRect(tester).contains(lockedPoint),
      isTrue,
      reason: 'band-locked cell $locked must be visible at $lockedPoint',
    );
    expect(find.bySemanticsLabel('Place T1 rig at (4,1).'), findsNothing);
    handle.dispose();
  });

  testWidgets('aligns deploy action hit areas with the visible cells', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await _pumpMap(
      tester,
      _view(
        MiningSiteId.landingBasin,
        mines: minesAt({}, exhausted: {0, 1, 6, 7}),
        selectedBayId: DockBayId.b1,
      ),
      (_) {},
      size: const Size(390, 844),
      viewportInsets: const EdgeInsets.fromLTRB(58, 134, 96, 196),
    );
    await tester.pump(); // let the initial frame and overlay settle

    const cell = MiningGridCell(0, 8);
    void expectAligned() {
      final node = tester.getSemantics(
        find.byKey(const Key('mining-deploy-cell-0-8')),
      );
      final global = MatrixUtils.transformRect(node.transform!, node.rect);
      // A hit area must not inherit the scene's FittedBox scale; that scale
      // was what displaced the browser rect from the visible cell.
      expect(node.transform!.entry(0, 0), closeTo(1, .001));
      expect(node.transform!.entry(1, 1), closeTo(1, .001));
      final center = _cellPoint(tester, cell);
      final size = miningGridCellSize * _sceneScale(tester);
      expect(global.center.dx, closeTo(center.dx, .5));
      expect(global.center.dy, closeTo(center.dy, .5));
      expect(global.width, closeTo(size, .1));
    }

    expectAligned();
    final target = math.min(
      _position(tester).pixels + 120,
      _position(tester).maxScrollExtent,
    );
    _position(tester).jumpTo(target);
    await tester.pump();
    expectAligned();
    handle.dispose();
  });

  testWidgets('re-syncs action hit areas after a resize clamps the scroll', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await _pumpMap(
      tester,
      _view(MiningSiteId.landingBasin, selectedBayId: DockBayId.b1),
      (_) {},
      size: const Size(390, 844),
      viewportInsets: const EdgeInsets.fromLTRB(58, 134, 96, 303.5),
    );
    await tester.pump(); // initial clamped frame

    const cell = MiningGridCell(7, 19);
    void expectAligned() {
      final node = tester.getSemantics(
        find.byKey(const Key('mining-deploy-cell-7-19')),
      );
      final global = MatrixUtils.transformRect(node.transform!, node.rect);
      final center = _cellPoint(tester, cell);
      final size = miningGridCellSize * _sceneScale(tester);
      expect(global.center.dx, closeTo(center.dx, .5));
      expect(global.center.dy, closeTo(center.dy, .5));
      expect(global.width, closeTo(size, .1));
    }

    expectAligned();
    // Growing the viewport shrinks the scroll extent from 666 to 562 and
    // clamps the offset during layout, without a normal scroll notification.
    // The first frame after the resize must already carry aligned hit areas;
    // do not wait for a later post-frame recovery.
    tester.view.physicalSize = const Size(390, 948);
    await tester.pump();
    expectAligned();
    handle.dispose();
  });

  testWidgets('keeps action hit areas on the resize focal offset', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await _pumpMap(
      tester,
      _view(MiningSiteId.landingBasin, selectedBayId: DockBayId.b1),
      (_) {},
      size: const Size(390, 649),
      viewportInsets: const EdgeInsets.fromLTRB(58, 134, 96, 303.5),
    );
    await tester.pump(); // initial clamped frame

    const cell = MiningGridCell(7, 19);
    void expectAligned() {
      final node = tester.getSemantics(
        find.byKey(const Key('mining-deploy-cell-7-19')),
      );
      final global = MatrixUtils.transformRect(node.transform!, node.rect);
      final center = _cellPoint(tester, cell);
      final size = miningGridCellSize * _sceneScale(tester);
      expect(global.center.dx, closeTo(center.dx, .5));
      expect(global.center.dy, closeTo(center.dy, .5));
      expect(global.width, closeTo(size, .1));
    }

    _position(tester).jumpTo(400);
    await tester.pump();
    expectAligned();

    // Growing the viewport to 844 moves the interior focal offset 400 to
    // 302.5 through the resize physics' correctPixels, which notifies no
    // listener. The first resized frame must still place the action on the
    // painted cell.
    tester.view.physicalSize = const Size(390, 844);
    await tester.pump();
    expect(_position(tester).pixels, closeTo(302.5, .5));
    expectAligned();

    _position(tester).jumpTo(300);
    await tester.pump();
    expectAligned();

    // Padding that trades top for bottom leaves the content height and the
    // viewport unchanged, so the viewport never asks the physics to correct.
    // Assert on the first frame: a correction that arrives a frame late would
    // leave that frame's actions on the old offset.
    await _pumpMap(
      tester,
      _view(MiningSiteId.landingBasin, selectedBayId: DockBayId.b1),
      (_) {},
      size: const Size(390, 844),
      viewportInsets: const EdgeInsets.fromLTRB(58, 154, 96, 283.5),
      pumpAfterAttach: false,
    );
    expect(_position(tester).pixels, closeTo(308.5, .5));
    expectAligned();
    handle.dispose();
  });

  testWidgets('keeps a top-pinned locked band visible after rotation', (
    tester,
  ) async {
    await _pumpMap(
      tester,
      _view(MiningSiteId.landingBasin),
      (_) {},
      size: const Size(390, 844),
    );

    await tester.tap(find.byKey(const Key('mining-depth-rail-motherlode')));
    await tester.pump();
    expect(_position(tester).pixels, 0);

    tester.view.physicalSize = const Size(844, 390);
    await tester.pump();
    await tester.pump();

    final notice = tester.getRect(
      find.byKey(const Key('mining-band-lock-motherlode')),
    );
    final map = _mapRect(tester);
    expect(
      map.contains(notice.center),
      isTrue,
      reason: 'locked Motherlode notice $notice must stay in map $map',
    );
  });

  testWidgets('restores the resize focal position before the first paint', (
    tester,
  ) async {
    await _pumpMap(
      tester,
      _view(MiningSiteId.landingBasin),
      (_) {},
      size: const Size(390, 500),
    );

    final position = _position(tester);
    position.jumpTo(100);
    await tester.pump();
    final focalSceneY =
        (100 + 500 / 2) / (390 / miningGridSceneWidth).clamp(0.0, 1.0);
    double? paintedPixels;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      paintedPixels = position.pixels;
    });

    tester.view.physicalSize = const Size(500, 390);
    await tester.pump();

    final expected =
        focalSceneY * (500 / miningGridSceneWidth).clamp(0.0, 1.0) - 390 / 2;
    expect(
      paintedPixels,
      closeTo(expected, .5),
      reason: 'the first resized frame must already use the focal offset',
    );
    expect(position.pixels, closeTo(expected, .5));
  });

  testWidgets('prevents bounce overscroll from displacing action hit areas', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final handle = tester.ensureSemantics();
    await _pumpMap(
      tester,
      _view(MiningSiteId.landingBasin, selectedBayId: DockBayId.b1),
      (_) {},
      size: const Size(390, 844),
      viewportInsets: const EdgeInsets.fromLTRB(58, 134, 96, 303.5),
    );
    await tester.pump();
    final position = _position(tester);
    position.jumpTo(position.maxScrollExtent);
    await tester.pump();

    // Drag upward past the bottom and hold: iOS bouncing physics would paint
    // the grid past the extent while clamped action rects stay behind.
    final gesture = await tester.startGesture(const Offset(195, 500));
    for (var i = 0; i < 8; i++) {
      await gesture.moveBy(const Offset(0, -20));
      await tester.pump();
    }

    expect(
      position.pixels,
      lessThanOrEqualTo(position.maxScrollExtent + .5),
      reason: 'the map must not overscroll; hitboxes cannot track a bounce',
    );

    final node = tester.getSemantics(
      find.byKey(const Key('mining-deploy-cell-7-19')),
    );
    final action = MatrixUtils.transformRect(node.transform!, node.rect);
    final scale = _sceneScale(tester);
    final cellSize = miningGridCellSize * scale;
    final expectedY =
        _mapRect(tester).top + 134 + 19.5 * cellSize - position.pixels;
    expect(action.center.dy, closeTo(expectedY, .5));

    await gesture.up();
    await tester.pumpAndSettle();
    // Reset in-body: the post-test foundation-variable check can run before
    // tearDown callbacks on some platforms.
    debugDefaultTargetPlatformOverride = null;
    handle.dispose();
  });

  testWidgets('scrolls with a mouse drag', (tester) async {
    await _pumpMap(
      tester,
      _view(MiningSiteId.landingBasin),
      (_) {},
      size: const Size(390, 500),
    );
    final position = _position(tester);
    position.jumpTo(0);
    await tester.pump();

    await tester.drag(
      find.byKey(const Key('mining-grid-scroll')),
      const Offset(0, -80),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pump();

    expect(position.pixels, greaterThan(0));
  });

  testWidgets('prevents bounce overscroll above the top from moving actions', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final handle = tester.ensureSemantics();
    await _pumpMap(
      tester,
      _view(
        MiningSiteId.landingBasin,
        selectedBayId: DockBayId.b1,
        mines: minesAt({}, exhausted: {0, 1}),
      ),
      (_) {},
      size: const Size(390, 844),
      viewportInsets: const EdgeInsets.fromLTRB(58, 134, 96, 303.5),
    );
    final position = _position(tester);
    position.jumpTo(0);
    await tester.pump();

    // Drag downward past the top and hold: iOS bouncing physics would paint
    // the grid above the extent while clamped action rects stay behind.
    final gesture = await tester.startGesture(const Offset(195, 300));
    for (var i = 0; i < 8; i++) {
      await gesture.moveBy(const Offset(0, 20));
      await tester.pump();
    }

    expect(
      position.pixels,
      greaterThanOrEqualTo(-.5),
      reason: 'the map must not overscroll; hitboxes cannot track a bounce',
    );

    final node = tester.getSemantics(
      find.byKey(const Key('mining-deploy-cell-7-14')),
    );
    final action = MatrixUtils.transformRect(node.transform!, node.rect);
    final scale = _sceneScale(tester);
    final cellSize = miningGridCellSize * scale;
    final expectedTop = _mapRect(tester).top + 134 + 14 * cellSize;
    expect(action.top, closeTo(expectedTop, .5));

    await gesture.up();
    await tester.pumpAndSettle();
    debugDefaultTargetPlatformOverride = null;
    handle.dispose();
  });

  testWidgets('keeps the whole-map tap action off merged deposit semantics', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await _pumpMap(
      tester,
      _view(
        MiningSiteId.landingBasin,
        surveying: 1,
        selectedBayId: DockBayId.b1,
      ),
      (_) {},
    );

    _position(tester).jumpTo(0);
    await tester.pump();
    final motherlode = tester.getSemantics(
      find.bySemanticsLabel(RegExp(r'Gold resource 4x4, 0 miners')),
    );
    expect(
      motherlode.getSemanticsData().hasAction(SemanticsAction.tap),
      isFalse,
      reason: 'the map must not expose a single centre tap over all resources',
    );
    handle.dispose();
  });

  testWidgets('physical taps still place at the exact cell with a rig '
      'selected', (tester) async {
    final taps = <MiningGridCell>[];
    const cells = [MiningGridCell(0, 21), MiningGridCell(11, 21)];
    expect(
      deployableMiningCells(
        _content.site(MiningSiteId.landingBasin),
        openBands: 1,
      ),
      containsAll(cells),
      reason: 'both edge pocket perimeter cells must be legal targets',
    );
    await _pumpMap(
      tester,
      _view(
        MiningSiteId.landingBasin,
        surveying: 1,
        selectedBayId: DockBayId.b1,
      ),
      taps.add,
    );

    for (final cell in cells) {
      final point = await _revealCell(tester, cell);
      await tester.tapAt(point);
      await tester.pump();
      expect(taps, contains(cell));
    }
  });

  testWidgets('labels deposits with footprint, miners, and free slots', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await _pumpMap(
      tester,
      _view(
        MiningSiteId.landingBasin,
        mines: minesAt({}, exhausted: {0, 1}),
        rigs: const [
          MiningRigPlacement(tier: RigTier.t1, cell: MiningGridCell(0, 14)),
        ],
      ),
      (_) {},
    );

    // The rig at (0,14) mines the 2x2 seam at (0,15): one miner, one of its
    // two authored slots free.
    expect(
      find.bySemanticsLabel(
        RegExp(r'Gold resource 2x2, 1 miners, 1 of 2 slots free\.'),
      ),
      findsOneWidget,
    );
    // Locked bands keep their exhaustion requirement in semantics while they
    // are visible; scroll each band into view before reading its label.
    _position(tester).jumpTo(450);
    await tester.pump();
    expect(
      find.bySemanticsLabel(
        RegExp(
          r'Gold resource 3x3, 0 miners, 3 of 3 slots free\. '
          r'Exhaust 2 seams to dig deeper · 0/2',
        ),
      ),
      findsWidgets,
    );
    _position(tester).jumpTo(0);
    await tester.pump();
    expect(
      find.bySemanticsLabel(
        RegExp(
          r'Gold resource 4x4, 0 miners, 4 of 4 slots free\. '
          r'Exhaust 2 seams to dig deeper · 0/2',
        ),
      ),
      findsOneWidget,
    );
    handle.dispose();
  });

  testWidgets('scales the scene to the viewport width and frames the highest '
      'open band', (tester) async {
    const insets = EdgeInsets.fromLTRB(58, 100, 96, 196);
    final view = _view(MiningSiteId.landingBasin);
    await _pumpMap(
      tester,
      view,
      (_) {},
      size: const Size(390, 844),
      viewportInsets: insets,
    );

    final surface = _surfaceRect(tester);
    expect(surface.width, closeTo(390, .01));
    expect(
      surface.height,
      closeTo(miningGridSceneHeight * 390 / miningGridSceneWidth, .01),
    );
    // Highest open band is seams (row 13): the target is the scaled row
    // offset in scroll-content coordinates, clamped to the scroll extent.
    final expected = math.min(
      13 * miningGridCellSize * 390 / miningGridSceneWidth,
      _position(tester).maxScrollExtent,
    );
    expect(_position(tester).pixels, closeTo(expected, .5));
  });

  testWidgets('frames once and never reframes when a band opens', (
    tester,
  ) async {
    const insets = EdgeInsets.fromLTRB(58, 100, 96, 196);
    await _pumpMap(
      tester,
      _view(MiningSiteId.landingBasin),
      (_) {},
      size: const Size(390, 844),
      viewportInsets: insets,
    );
    final framed = _position(tester).pixels;

    // The locked seam band is exposed on the rail and the label row.
    final semantics = tester.ensureSemantics();
    expect(
      find.bySemanticsLabel(
        'Jump to Seams band. Exhaust 2 pockets to dig deeper · 0/2',
      ),
      findsOneWidget,
    );
    expect(find.byKey(const Key('mining-band-lock-seams')), findsOneWidget);
    expect(find.byKey(const Key('mining-band-lock-lodes')), findsOneWidget);

    // The entry frame sits at the maximum extent here; jump in range toward
    // the top so a reframe to the initial or newly opened band is detectable.
    _position(tester).jumpTo(framed - 120);
    await tester.pump();
    final scrolled = _position(tester).pixels;
    expect(scrolled, isNot(framed));

    // The same site key rebuilds after two distinct pockets dried; the rail
    // updates but the player's scroll position stays put.
    await _pumpMap(
      tester,
      _view(MiningSiteId.landingBasin, mines: minesAt({}, exhausted: {0, 1})),
      (_) {},
      size: const Size(390, 844),
      viewportInsets: insets,
    );
    expect(_position(tester).pixels, scrolled);
    expect(find.byKey(const Key('mining-band-lock-seams')), findsNothing);
    expect(find.byKey(const Key('mining-band-lock-lodes')), findsOneWidget);
    expect(
      find.byKey(const Key('mining-band-lock-motherlode')),
      findsOneWidget,
    );
    expect(find.bySemanticsLabel('Jump to Seams band'), findsOneWidget);
    expect(
      find.bySemanticsLabel(
        'Jump to Lodes band. Exhaust 2 seams to dig deeper · 0/2',
      ),
      findsOneWidget,
    );
    expect(
      find.bySemanticsLabel(
        'Jump to Motherlode band. Exhaust 2 seams to dig deeper · 0/2',
      ),
      findsOneWidget,
    );
    semantics.dispose();
  });

  testWidgets('centers the scene on wide viewports without horizontal pan', (
    tester,
  ) async {
    await _pumpMap(
      tester,
      _view(MiningSiteId.landingBasin),
      (_) {},
      size: const Size(1024, 768),
    );

    final surface = _surfaceRect(tester);
    expect(surface.width, miningGridSceneWidth);
    expect(surface.left, closeTo((1024 - miningGridSceneWidth) / 2, .01));
    expect(tester.takeException(), isNull);
  });

  testWidgets('keeps the scroll position across a same-site view rebuild', (
    tester,
  ) async {
    const rigs = [
      MiningRigPlacement(tier: RigTier.t1, cell: MiningGridCell(0, 14)),
    ];
    const insets = EdgeInsets.fromLTRB(58, 100, 96, 196);
    await _pumpMap(
      tester,
      _view(MiningSiteId.landingBasin, rigs: rigs),
      (_) {},
      size: const Size(390, 844),
      viewportInsets: insets,
    );
    _position(tester).jumpTo(80);
    await tester.pump();
    final scrolled = _position(tester).pixels;

    await _pumpMap(
      tester,
      _view(MiningSiteId.landingBasin, rigs: rigs),
      (_) {},
      size: const Size(390, 844),
      viewportInsets: insets,
    );
    expect(_position(tester).pixels, scrolled);
  });

  testWidgets('frames fresh on site change and re-entry', (tester) async {
    const insets = EdgeInsets.fromLTRB(58, 100, 96, 196);
    await _pumpMap(
      tester,
      _view(MiningSiteId.landingBasin),
      (_) {},
      size: const Size(390, 844),
      viewportInsets: insets,
    );
    final framed = _position(tester).pixels;
    // framed is the maximum extent here; an in-range offset keeps this
    // deterministic and still differs from a fresh frame.
    _position(tester).jumpTo(framed - 100);
    await tester.pump();

    // A site swap remounts the keyed map with its own fresh frame.
    await _pumpMap(
      tester,
      _view(MiningSiteId.carbonRidge),
      (_) {},
      size: const Size(390, 844),
      viewportInsets: insets,
    );
    expect(_position(tester).pixels, closeTo(framed, .5));

    // Re-entry after the map unmounts also frames fresh.
    _position(tester).jumpTo(framed - 100);
    await tester.pump();
    await tester.pumpWidget(const SizedBox.shrink());
    await _pumpMap(
      tester,
      _view(MiningSiteId.landingBasin),
      (_) {},
      size: const Size(390, 844),
      viewportInsets: insets,
    );
    expect(_position(tester).pixels, closeTo(framed, .5));
  });

  testWidgets('announces the upgrade action on a matching selected rig', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    final taps = <MiningGridCell>[];
    await _pumpMap(
      tester,
      _view(
        MiningSiteId.landingBasin,
        rigs: const [
          MiningRigPlacement(tier: RigTier.t1, cell: MiningGridCell(0, 14)),
        ],
        selectedBayId: DockBayId.b1,
      ),
      taps.add,
    );

    final upgrade = _rigSemantics(
      'T1 rig at (0,14) mining deposit (0,15). Upgrade to T2.',
      enabled: true,
    );
    expect(upgrade, findsOneWidget);

    tester.semantics.performAction(
      find.semantics.byLabel(
        RegExp(r'T1 rig at \(0,14\) mining deposit \(0,15\)\. Upgrade to T2\.'),
      ),
      SemanticsAction.tap,
    );
    expect(taps.single, const MiningGridCell(0, 14));
    handle.dispose();
  });

  testWidgets('a full dock still enables a valid placed upgrade', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await _pumpMap(
      tester,
      _view(
        MiningSiteId.landingBasin,
        rigs: const [
          MiningRigPlacement(tier: RigTier.t1, cell: MiningGridCell(0, 14)),
        ],
        selectedBayId: DockBayId.b1,
        dockBays: const {
          DockBayId.b1: RigTier.t1,
          DockBayId.b2: RigTier.t1,
          DockBayId.b3: RigTier.t1,
          DockBayId.b4: RigTier.t1,
        },
      ),
      (_) {},
    );

    expect(
      _rigSemantics(
        'T1 rig at (0,14) mining deposit (0,15). Upgrade to T2.',
        enabled: true,
      ),
      findsOneWidget,
    );
    expect(find.bySemanticsLabel(RegExp('Dock is full')), findsNothing);
    handle.dispose();
  });

  testWidgets('reports merge-rule failures on selected upgrade targets', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    final view = _view(
      MiningSiteId.landingBasin,
      rigs: const [
        MiningRigPlacement(tier: RigTier.t1, cell: MiningGridCell(0, 14)),
        MiningRigPlacement(tier: RigTier.t5, cell: MiningGridCell(1, 14)),
      ],
      selectedBayId: DockBayId.b1,
      dockBays: const {DockBayId.b1: RigTier.t5},
    );
    await _pumpMap(tester, view, (_) {});

    expect(
      _rigSemantics(
        'T1 rig at (0,14) mining deposit (0,15). Rigs must be the same tier.',
        enabled: false,
      ),
      findsOneWidget,
    );
    expect(
      _rigSemantics(
        'T5 rig at (1,14) mining deposit (0,15). T5 rigs cannot merge.',
        enabled: false,
      ),
      findsOneWidget,
    );
    handle.dispose();
  });

  testWidgets('feeds upgrade targets to the grid painter as a second set', (
    tester,
  ) async {
    const cells = [MiningGridCell(0, 14), MiningGridCell(7, 14)];
    final view = _view(
      MiningSiteId.landingBasin,
      rigs: [
        MiningRigPlacement(tier: RigTier.t1, cell: cells[0]),
        MiningRigPlacement(tier: RigTier.t5, cell: cells[1]),
      ],
      selectedBayId: DockBayId.b1,
    );
    expect(view.upgradeableCells, {cells[0]});
    await _pumpMap(tester, view, (_) {});

    final painter =
        tester
                .widget<CustomPaint>(
                  find.descendant(
                    of: find.byKey(const Key('mining-grid-surface')),
                    matching: find.byWidgetPredicate(
                      (widget) =>
                          widget is CustomPaint &&
                          widget.painter is MiningGridPainter,
                    ),
                  ),
                )
                .painter
            as MiningGridPainter;
    expect(painter.width, 12);
    expect(painter.height, 22);
    expect(painter.upgradeableCells, {cells[0]});
    expect(painter.deployableCells, view.deployableCells);
  });

  testWidgets('keeps recall semantics while no dock rig is selected', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await _pumpMap(
      tester,
      _view(
        MiningSiteId.landingBasin,
        mines: minesAt({}, exhausted: {0, 1}),
        rigs: const [
          MiningRigPlacement(tier: RigTier.t1, cell: MiningGridCell(0, 14)),
        ],
      ),
      (_) {},
    );

    expect(
      _rigSemantics('T1 rig at (0,14) mining deposit (0,15).', enabled: true),
      findsOneWidget,
    );
    expect(find.bySemanticsLabel(RegExp('Upgrade to')), findsNothing);
    handle.dispose();
  });

  testWidgets('renders one tier chip and one actionable rig node per rig', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    // One animated and one static site, with two legal rigs on distinct
    // resources.
    final cases = <(MiningSiteId, List<MiningRigPlacement>)>[
      (
        MiningSiteId.landingBasin,
        const [
          MiningRigPlacement(tier: RigTier.t1, cell: MiningGridCell(0, 14)),
          MiningRigPlacement(tier: RigTier.t3, cell: MiningGridCell(7, 14)),
        ],
      ),
      (
        staticMiningSiteId,
        const [
          MiningRigPlacement(tier: RigTier.t1, cell: MiningGridCell(0, 14)),
          MiningRigPlacement(tier: RigTier.t3, cell: MiningGridCell(7, 14)),
        ],
      ),
    ];
    for (final (siteId, rigs) in cases) {
      await _pumpMap(tester, _view(siteId, rigs: rigs), (_) {});

      expect(_chips(), findsNWidgets(rigs.length), reason: siteId.name);
      expect(
        _rigSemanticsNodes(),
        findsNWidgets(rigs.length),
        reason: siteId.name,
      );
      for (final rig in rigs) {
        final chip = find.byKey(_chipKey(rig.cell));
        expect(chip, findsOneWidget, reason: '${siteId.name} ${rig.cell}');
        expect(
          find.descendant(of: chip, matching: find.byType(IgnorePointer)),
          findsOneWidget,
        );
        expect(
          find.descendant(of: chip, matching: find.byType(ExcludeSemantics)),
          findsOneWidget,
        );
        expect(
          _chipLabel(tester, rig.cell),
          rig.tier.name.toUpperCase(),
          reason: '${siteId.name} ${rig.cell}',
        );
      }
    }
    handle.dispose();
  });

  testWidgets('golds the same chip only for a matching upgrade target', (
    tester,
  ) async {
    const eligible = MiningGridCell(0, 14);
    const mismatched = MiningGridCell(1, 14);
    const topTier = MiningGridCell(7, 14);
    const gold = Color(0xFFF5B44C);
    final view = _view(
      MiningSiteId.landingBasin,
      rigs: const [
        MiningRigPlacement(tier: RigTier.t1, cell: eligible),
        MiningRigPlacement(tier: RigTier.t2, cell: mismatched),
        MiningRigPlacement(tier: RigTier.t5, cell: topTier),
      ],
      selectedBayId: DockBayId.b1,
      dockBays: const {DockBayId.b1: RigTier.t1},
    );
    expect(view.upgradeableCells, {eligible});
    await _pumpMap(tester, view, (_) {});

    expect(_chips(), findsNWidgets(3));
    expect(_chipLabel(tester, eligible), 'T1→T2');
    expect(_chipLabel(tester, mismatched), 'T2');
    expect(_chipLabel(tester, topTier), 'T5');
    expect(_chipFill(tester, eligible), gold);
    expect(_chipColor(tester, eligible), const Color(0xFF04121A));
    expect(_chipFill(tester, mismatched), isNot(gold));
    expect(_chipColor(tester, mismatched), isNot(const Color(0xFF04121A)));
    expect(_chipFill(tester, topTier), isNot(gold));
    expect(_chipColor(tester, topTier), isNot(const Color(0xFF04121A)));
  });

  testWidgets('keeps the widest T4→T5 chip legible at both text scales', (
    tester,
  ) async {
    const cell = MiningGridCell(0, 14);
    const darkInk = Color(0xFF04121A);
    const upgradeGold = Color(0xFFF5B44C);
    final chipHeights = <double>[];
    for (final scale in [1.0, 1.3]) {
      final view = _view(
        MiningSiteId.landingBasin,
        rigs: const [MiningRigPlacement(tier: RigTier.t4, cell: cell)],
        selectedBayId: DockBayId.b1,
        dockBays: const {DockBayId.b1: RigTier.t4},
      );
      expect(view.upgradeableCells, {cell});
      await _pumpMap(tester, view, (_) {}, textScale: scale);

      expect(_chips(), findsOneWidget, reason: 'text scale $scale');
      expect(_rigSemanticsNodes(), findsOneWidget, reason: 'text scale $scale');
      final chip = find.byKey(_chipKey(cell));
      chipHeights.add(tester.getRect(chip).height);
      final label = find.descendant(of: chip, matching: find.byType(Text));
      expect(tester.widget<Text>(label).data, 'T4→T5');
      expect(
        tester.getRect(label).height,
        greaterThanOrEqualTo(6),
        reason: 'text scale $scale',
      );

      expect(_chipFill(tester, cell), upgradeGold);
      final ink = _chipColor(tester, cell)!;
      expect(ink, darkInk);
      expect(
        _contrastRatio(ink, upgradeGold),
        greaterThanOrEqualTo(4.5),
        reason: 'text scale $scale',
      );
    }
    // The top-edge anchor has a fixed scene-space height: text scale changes
    // the label inside it, never the chip chrome.
    expect(chipHeights[1], chipHeights[0]);
  });

  testWidgets('never golds a chip while no dock rig is selected', (
    tester,
  ) async {
    const cell = MiningGridCell(0, 14);
    final view = _view(
      MiningSiteId.landingBasin,
      rigs: const [MiningRigPlacement(tier: RigTier.t1, cell: cell)],
    );
    expect(view.upgradeableCells, isEmpty);
    await _pumpMap(tester, view, (_) {});

    expect(_chipLabel(tester, cell), 'T1');
    expect(find.textContaining('→'), findsNothing);
  });

  testWidgets('keeps a below-rig damage label clear of the tier chip', (
    tester,
  ) async {
    // A legal rig below the pocket at (0,20) has its strike midpoint label
    // exactly on the rig cell's top edge, where the top-anchored chip paints.
    const rigCell = MiningGridCell(0, 21);
    const damageKey = Key('landing-basin-damage-0-21');
    await warmDepositFrames(tester, MiningDepositFrames.gold);
    final fullMines = [
      for (var index = 0; index < MiningContentRegistry.minesPerSite; index++)
        const MineProgress(),
    ];
    final struckMines = [...fullMines]
      ..[0] = const MineProgress(remainingHp: 30, everExhausted: true);
    for (final scale in [1.0, 1.3, 2.0]) {
      await tester.pumpWidget(const SizedBox.shrink());
      await _pumpMap(
        tester,
        _view(
          MiningSiteId.landingBasin,
          content: _finiteContent,
          mines: fullMines,
          rigs: const [MiningRigPlacement(tier: RigTier.t1, cell: rigCell)],
        ),
        (_) {},
        impactSequence: 0,
        reducedMotion: true,
        textScale: scale,
      );
      await _pumpMap(
        tester,
        _view(
          MiningSiteId.landingBasin,
          content: _finiteContent,
          mines: struckMines,
          rigs: const [MiningRigPlacement(tier: RigTier.t1, cell: rigCell)],
        ),
        (_) {},
        impactSequence: 1,
        reducedMotion: true,
        textScale: scale,
      );
      await tester.pump(const Duration(milliseconds: 470));

      final label = find.byKey(damageKey);
      expect(label, findsOneWidget, reason: 'text scale $scale');
      expect(
        tester
            .widget<Text>(
              find.descendant(of: label, matching: find.byType(Text)),
            )
            .data,
        '-10',
        reason: 'text scale $scale',
      );
      final chip = tester.getRect(find.byKey(_chipKey(rigCell)));
      final damage = tester.getRect(label);
      expect(
        chip.overlaps(damage),
        isFalse,
        reason: 'text scale $scale: chip $chip overlaps damage label $damage',
      );
      expect(
        damage.top,
        greaterThanOrEqualTo(chip.bottom),
        reason: 'text scale $scale',
      );
      expect(
        damage.bottom,
        lessThanOrEqualTo((rigCell.y + 1) * miningGridCellSize),
        reason: 'text scale $scale',
      );
      final hp = tester.getRect(
        find.byKey(const Key('mining-deposit-hp-0-20-1')),
      );
      expect(
        damage.overlaps(hp),
        isFalse,
        reason: 'text scale $scale: damage $damage overlaps HP $hp',
      );
    }
  }, skip: kIsWeb);

  testWidgets('draws one static Motherlode halo behind the object layer', (
    tester,
  ) async {
    for (final siteId in [MiningSiteId.landingBasin, staticMiningSiteId]) {
      await _pumpMap(tester, _view(siteId), (_) {}, reducedMotion: false);
      expect(
        find.byKey(const Key('mining-motherlode-halo')),
        findsOneWidget,
        reason: siteId.name,
      );
      expect(
        find.descendant(
          of: find.byKey(const Key('mining-motherlode-halo')),
          matching: find.byType(TickerMode),
        ),
        findsNothing,
        reason: 'the halo never gets a ticker',
      );
    }

    await _pumpMap(tester, _view(MiningSiteId.landingBasin), (_) {});
    expect(find.byKey(const Key('mining-motherlode-halo')), findsNothing);
  });

  testWidgets('hides the grid until its initial band frame is applied', (
    tester,
  ) async {
    await _pumpMap(
      tester,
      _view(MiningSiteId.landingBasin),
      (_) {},
      pumpAfterAttach: false,
    );

    double opacity() => tester
        .widget<Opacity>(
          find.byKey(const Key('mining-grid-initial-frame-opacity')),
        )
        .opacity;
    expect(opacity(), 0);
    await tester.pump();
    expect(opacity(), 1);
  });

  testWidgets('ignores grid taps until the initial frame is visible', (
    tester,
  ) async {
    final taps = <MiningGridCell>[];
    await _pumpMap(
      tester,
      _view(MiningSiteId.landingBasin),
      taps.add,
      pumpAfterAttach: false,
    );

    await tester.tapAt(const Offset(100, 100));
    expect(taps, isEmpty);
  });

  testWidgets('keeps band targets map-local below a scaling ancestor', (
    tester,
  ) async {
    const insets = EdgeInsets.only(top: 50, bottom: 50);
    await _pumpMap(
      tester,
      _view(MiningSiteId.landingBasin),
      (_) {},
      size: const Size(430, 423),
      viewportInsets: insets,
      ancestorScale: 1.25,
    );

    // The scaling ancestor must not scale the rail collision rects in map
    // coordinates: the fresh-site pocket frame is the same as the unscaled
    // 430x423 case. Transform.scale paints only, so the map still lays out
    // at 430x423 and the frame is the pinned maximum extent.
    expect(
      _position(tester).pixels,
      closeTo(
        50 + 50 + miningGridSceneHeight * 430 / miningGridSceneWidth - 423,
        .5,
      ),
    );
  });

  testWidgets('keeps deposit semantics only while they are visible', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await _pumpMap(
      tester,
      _view(MiningSiteId.landingBasin),
      (_) {},
      size: const Size(390, 500),
    );

    _position(tester).jumpTo(_position(tester).maxScrollExtent);
    await tester.pump();
    expect(
      find.bySemanticsLabel(RegExp(r'Gold resource 4x4')),
      findsNothing,
      reason: 'the Motherlode is scrolled out of view at maximum scroll',
    );
    expect(
      find.bySemanticsLabel(RegExp(r'Gold resource 1x1')),
      findsWidgets,
      reason: 'visible pocket deposits keep their labels',
    );

    _position(tester).jumpTo(0);
    await tester.pump();
    expect(find.bySemanticsLabel(RegExp(r'Gold resource 4x4')), findsOneWidget);
    handle.dispose();
  });

  testWidgets('does not clip oversized edge art to the logical grid', (
    tester,
  ) async {
    // A 720dp viewport leaves horizontal margin around the unscaled 672dp
    // scene, so the x=0 pocket's overscan is inside the map even though it
    // crosses the logical grid edge.
    final boundaryKey = GlobalKey();
    await _pumpMap(
      tester,
      _view(staticMiningSiteId),
      (_) {},
      size: const Size(720, 500),
      repaintBoundaryKey: boundaryKey,
    );

    final surface = _surfaceRect(tester);
    final edgeDeposit = find.byKey(const Key('static-deposit-0-20-1'));
    expect(edgeDeposit, findsOneWidget);
    final art = tester.getRect(
      find.descendant(of: edgeDeposit, matching: find.byType(Image)),
    );
    final scale = surface.width / miningGridSceneWidth;
    final logicalLeft = surface.left;
    expect(scale, 1, reason: 'the fixture needs an unscaled scene');
    expect(art.width, depositVisualSize(1));
    expect(art.left, lessThan(logicalLeft));
    expect(
      art.left,
      greaterThan(_mapRect(tester).left),
      reason: 'the overscan must have room to remain visible in the viewport',
    );
    // Walk only the chain between the art and the scene surface: the outer
    // scroll view necessarily clips, while nothing inside the scene may clip
    // the deposit's overscan.
    final clippedAncestors = <Widget>[];
    tester.element(edgeDeposit).visitAncestorElements((element) {
      final widget = element.widget;
      if ((widget is Stack && widget.clipBehavior != Clip.none) ||
          (widget is ClipRect && widget.clipBehavior != Clip.none) ||
          (widget is ClipRRect && widget.clipBehavior != Clip.none) ||
          (widget is ClipPath && widget.clipBehavior != Clip.none)) {
        clippedAncestors.add(widget);
      }
      return widget.key != const Key('mining-grid-surface');
    });
    expect(
      clippedAncestors,
      isEmpty,
      reason: 'the deposit overscan must reach the scene edge unclipped',
    );

    // Image loading and canvas capture never complete on the browser test
    // platform, so the paint assertion is VM-only; the layout checks above
    // still run there.
    if (kIsWeb) return;
    final context = tester.element(find.byType(MiningGridMap));
    await tester.runAsync(() async {
      for (final image in tester.widgetList<Image>(find.byType(Image))) {
        await precacheImage(image.image, context);
      }
    });
    await tester.pump();

    // Paint, not layout: only the deposit's overscan can paint left of the
    // scene, because the cavern background is static and the scene content
    // starts at its own edge. Scrolling the art away must change those pixels,
    // so a clip anywhere above the surface fails here.
    final map = _mapRect(tester);
    final strip = Rect.fromLTRB(
      art.left + 2,
      art.center.dy - 16,
      logicalLeft - 2,
      art.center.dy + 16,
    ).shift(-map.topLeft);
    expect(strip.width, greaterThan(0), reason: 'fixture needs margin');
    Future<List<int>> capture() async {
      late List<int> rgba;
      await tester.runAsync(() async {
        final boundary =
            boundaryKey.currentContext!.findRenderObject()!
                as RenderRepaintBoundary;
        final image = await boundary.toImage();
        final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
        rgba = data!.buffer.asUint8List().toList();
        image.dispose();
      });
      return rgba;
    }

    final pixels = [
      for (var y = strip.top.round(); y < strip.bottom.round(); y++)
        for (var x = strip.left.round(); x < strip.right.round(); x++)
          (y * map.width.round() + x) * 4,
    ];
    final painted = await capture();
    final position = _position(tester);
    position.jumpTo(position.pixels - miningGridCellSize * 3);
    await tester.pump();
    final cleared = await capture();

    final changed = pixels
        .where(
          (i) => painted[i] != cleared[i] || painted[i + 1] != cleared[i + 1],
        )
        .length;
    expect(
      changed,
      greaterThan(pixels.length ~/ 10),
      reason: 'the pocket art must paint in the margin left of the grid',
    );
  });

  testWidgets('depth rail exposes four semantic targets and scrolls bands', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await _pumpMap(
      tester,
      _view(MiningSiteId.landingBasin),
      (_) {},
      size: const Size(390, 844),
      viewportInsets: const EdgeInsets.fromLTRB(58, 100, 96, 196),
    );

    for (final band in MiningBand.values) {
      expect(find.byKey(Key('mining-depth-rail-${band.name}')), findsOneWidget);
    }
    expect(find.bySemanticsLabel('Jump to Pockets band'), findsOneWidget);
    expect(
      find.bySemanticsLabel(
        'Jump to Lodes band. Exhaust 2 pockets to dig deeper · 0/2',
      ),
      findsOneWidget,
    );
    expect(
      find.bySemanticsLabel(
        'Jump to Motherlode band. Exhaust 2 pockets to dig deeper · 0/2',
      ),
      findsOneWidget,
    );

    _position(tester).jumpTo(0);
    await tester.pump();
    tester.semantics.performAction(
      find.semantics.byLabel('Jump to Pockets band'),
      SemanticsAction.tap,
    );
    await tester.pumpAndSettle();
    expect(
      _position(tester).pixels,
      closeTo(
        math.min(
          18 *
              miningGridCellSize *
              (390 / miningGridSceneWidth).clamp(0.0, 1.0),
          _position(tester).maxScrollExtent,
        ),
        .5,
      ),
    );
    handle.dispose();
  });

  testWidgets('depth rail Tab traversal reaches each band once and activates', (
    tester,
  ) async {
    const insets = EdgeInsets.fromLTRB(58, 100, 96, 196);
    await _pumpMap(
      tester,
      _view(MiningSiteId.landingBasin),
      (_) {},
      size: const Size(390, 844),
      viewportInsets: insets,
    );

    MiningBand focusedBand() {
      final context = FocusManager.instance.primaryFocus!.context!;
      final focused = find.byElementPredicate(
        (element) => identical(element, context),
      );
      for (final band in MiningBand.values) {
        if (find
            .ancestor(
              of: focused,
              matching: find.byKey(Key('mining-depth-rail-${band.name}')),
            )
            .evaluate()
            .isNotEmpty) {
          return band;
        }
      }
      fail('no depth rail target owns the focused node');
    }

    double target(MiningBand band) => math.min(
      band.labelRow *
          miningGridCellSize *
          (390 / miningGridSceneWidth).clamp(0.0, 1.0),
      _position(tester).maxScrollExtent,
    );

    final visited = <MiningBand>[];
    for (var i = 0; i < MiningBand.values.length; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      final band = focusedBand();
      expect(visited, isNot(contains(band)), reason: 'duplicate Tab stop');
      visited.add(band);

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(
        _position(tester).pixels,
        closeTo(target(band), .5),
        reason: '${band.name} Enter activation',
      );
    }
    expect(visited.toSet(), MiningBand.values.toSet());
  });

  testWidgets('uses scale-aware top and bottom-clear band targets', (
    tester,
  ) async {
    const insets = EdgeInsets.only(top: 50, bottom: 50);
    await _pumpMap(
      tester,
      _view(MiningSiteId.landingBasin),
      (_) {},
      size: const Size(430, 423),
      viewportInsets: insets,
    );

    final scale = 430 / miningGridSceneWidth;
    final maxExtent = _position(tester).maxScrollExtent;
    final pocketsTarget = MiningBand.pockets.labelRow * 56 * scale;
    expect(pocketsTarget, greaterThan(0), reason: 'target must be clear');
    // The fresh site frames its only open band (pockets), staying inside the
    // maximum extent.
    expect(_position(tester).pixels, lessThanOrEqualTo(maxExtent + .5));
    expect(
      tester.getRect(find.byKey(const Key('mining-band-label-pockets'))).bottom,
      greaterThan(0),
      reason: 'the label row must remain visible',
    );

    // The Motherlode prefers row 0 once digging opens it, and the taller
    // effective viewport already lifts its bottom placement row (row 6) out
    // of the bottom clearance, so no rescue scroll is needed. A locked band
    // instead keeps its requirement label visible.
    await _pumpMap(
      tester,
      _view(
        MiningSiteId.landingBasin,
        mines: openMotherlodeHistory(_content.site(MiningSiteId.landingBasin)),
      ),
      (_) {},
      size: const Size(430, 423),
      viewportInsets: insets,
    );
    await tester.tap(find.byKey(const Key('mining-depth-rail-motherlode')));
    await tester.pump();
    final cellSize = miningGridCellSize * scale;
    final motherlodeTarget = math.max(
      0.0,
      insets.top + 7 * cellSize - (423 - insets.bottom),
    );
    expect(_position(tester).pixels, closeTo(motherlodeTarget, .5));
    final bottomRowCenter = _cellPoint(tester, const MiningGridCell(4, 6));
    expect(
      bottomRowCenter.dy + cellSize / 2,
      lessThanOrEqualTo(423 - insets.bottom + .5),
      reason: 'the bottom placement row must end at or above the clear edge',
    );
  });

  testWidgets('retargets an in-flight rail jump after a viewport change', (
    tester,
  ) async {
    await _pumpMap(
      tester,
      _view(MiningSiteId.landingBasin),
      (_) {},
      size: const Size(390, 500),
      reducedMotion: false,
    );

    // The entry frame already sits at the Pockets target (the maximum
    // extent), which would no-op the jump; start from the top so the rail
    // tap produces a real in-flight animation.
    _position(tester).jumpTo(0);
    await tester.pump();
    await tester.tap(find.byKey(const Key('mining-depth-rail-pockets')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100)); // mid-flight

    // The band's scale-aware target moves with the new scale and extent; the
    // jump must not land on the stale 215dp offset.
    tester.view.physicalSize = const Size(480, 350);
    await tester.pump();
    await tester.pump(); // the retargeted animation's first tick

    // A second resize during the retargeted flight must re-arm tracking
    // again; a jumpTo retarget would cancel the animation, clear the band,
    // and stop chasing.
    tester.view.physicalSize = const Size(430, 500);
    await tester.pump();
    await tester.pump(); // the re-retargeted animation's first tick
    await tester.pump(const Duration(milliseconds: 400)); // finish the jump

    final position = _position(tester);
    expect(position.pixels, closeTo(position.maxScrollExtent, .5));
  });

  testWidgets('retargets an in-flight rail jump after HUD insets change', (
    tester,
  ) async {
    await _pumpMap(
      tester,
      _view(MiningSiteId.landingBasin),
      (_) {},
      size: const Size(390, 844),
      viewportInsets: const EdgeInsets.only(top: 134, bottom: 196),
      reducedMotion: false,
    );

    _position(tester).jumpTo(0);
    await tester.pump();
    await tester.tap(find.byKey(const Key('mining-depth-rail-pockets')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    await _pumpMap(
      tester,
      _view(MiningSiteId.landingBasin),
      (_) {},
      size: const Size(390, 844),
      viewportInsets: const EdgeInsets.only(top: 134, bottom: 303.5),
      reducedMotion: false,
    );
    await tester.pump(const Duration(milliseconds: 400));

    final position = _position(tester);
    expect(position.maxScrollExtent, greaterThan(201));
    expect(position.pixels, closeTo(position.maxScrollExtent, .5));
  });

  testWidgets('keeps a vertical rail, shrinking toward 36dp targets, above '
      'the reserved bottom row', (tester) async {
    Future<List<Rect>> pumpRail(
      double top,
      double bottom, {
      double? belowBottom,
    }) async {
      await _pumpMap(
        tester,
        _view(MiningSiteId.landingBasin),
        (_) {},
        size: const Size(390, 844),
        railTop: top,
        railBottom: bottom,
        railBelowBottom: belowBottom,
      );
      return [
        for (final band in _depthOrder())
          tester.getRect(find.byKey(Key('mining-depth-rail-${band.name}'))),
      ];
    }

    // A 248.75dp clear band leaves a 32.5dp bottom-row reserve (one scaled
    // cell) and 216.25dp of rail room: one column; the four 44dp targets
    // spread the remaining 40.25dp as gaps. Map-depth order puts the
    // Motherlode target first.
    var buttons = await pumpRail(100, 348.75);
    final reserve = miningGridCellSize * 390 / miningGridSceneWidth;
    final spreadGap = ((248.75 - reserve) - 4 * 44) / 3;
    expect(buttons.map((rect) => rect.left).toSet(), hasLength(1));
    for (var i = 0; i < buttons.length; i++) {
      expect(buttons[i].height, greaterThanOrEqualTo(44 - .01));
      if (i > 0) {
        expect(buttons[i].top - buttons[i - 1].bottom, closeTo(spreadGap, .01));
        expect(buttons[i].overlaps(buttons[i - 1]), isFalse);
      }
    }
    expect(buttons.first.top, 100);
    expect(buttons.last.bottom, closeTo(100 + 4 * 44 + 3 * spreadGap, .01));
    expect(
      buttons.last.bottom,
      lessThanOrEqualTo(
        348.75 - miningGridCellSize * 390 / miningGridSceneWidth,
      ),
    );

    // 200dp of rail room no longer needs the full 44dp pitch: the column
    // shrinks its targets toward the 36dp floor instead of becoming a row.
    buttons = await pumpRail(100, 300);
    expect(buttons.map((rect) => rect.left).toSet(), hasLength(1));
    for (var i = 0; i < buttons.length; i++) {
      expect(buttons[i].height, inInclusiveRange(36 - .01, 44));
      if (i > 0) expect(buttons[i].top, closeTo(buttons[i - 1].bottom, .01));
    }
    expect(buttons.first.top, 100);
    expect(buttons.last.bottom, lessThanOrEqualTo(300 - reserve + .01));

    // 76dp leaves 43.5dp above the 32.5dp bottom-row reserve, under four
    // 36dp targets: only then does the rail fall back to the high horizontal
    // row (the scene is shorter than this viewport, so the below-grid strip
    // is pinned to the viewport bottom by railBelowBottom).
    buttons = await pumpRail(100, 176, belowBottom: 500);
    expect(buttons.map((rect) => rect.top).toSet(), hasLength(1));
    expect(buttons.map((rect) => rect.left).toSet(), hasLength(4));
    for (final button in buttons) {
      expect(button.height, greaterThanOrEqualTo(44 - .01));
      expect(button.bottom, lessThanOrEqualTo(100 + 44 + .01));
    }
  });

  testWidgets('uses the strip width directly for the below-grid fit check', (
    tester,
  ) async {
    // left 32.3 and clear-right 208.4 give the row 176.1dp, enough for four
    // 44dp targets. Rebuilding that width through floating-point gaps and
    // adding the inset back overshoots the clear edge by 2.8e-14, which must
    // not keep the compact row over the grid.
    await _pumpMap(
      tester,
      _view(MiningSiteId.landingBasin),
      (_) {},
      size: const Size(390, 844),
      viewportInsets: const EdgeInsets.only(left: 32.3, bottom: 44),
      railTop: 100,
      railBottom: 140,
      railBelowClearRight: 208.4,
    );

    final rail = tester.getRect(find.byKey(const Key('mining-depth-rail')));
    expect(rail.left, closeTo(32.3, .001));
    expect(
      rail.top,
      closeTo(miningGridSceneHeight * 390 / miningGridSceneWidth, .5),
    );
  });

  testWidgets(
    'uses one high horizontal row when four 36dp targets cannot fit',
    (tester) async {
      // railBelowBottom pins the below-grid strip out of reach, so the row
      // must sit high inside the measured band.
      await _pumpMap(
        tester,
        _view(MiningSiteId.landingBasin),
        (_) {},
        size: const Size(390, 844),
        railTop: 134,
        railBottom: 289,
        railBelowBottom: 500,
      );
      final rail = tester.getRect(find.byKey(const Key('mining-depth-rail')));
      final buttons = [
        for (final band in _depthOrder())
          tester.getRect(find.byKey(Key('mining-depth-rail-${band.name}'))),
      ];

      // 155dp measured band: four independent 44dp targets sit high in one
      // row, leaving the band below clear for map interaction.
      expect(rail.top, 134);
      expect(rail.height, 44);
      expect(rail.width, 200);
      expect(rail.right, lessThanOrEqualTo(390 - 8 + .01));
      expect(buttons.map((rect) => rect.top).toSet(), hasLength(1));
      expect(buttons.map((rect) => rect.left).toSet(), hasLength(4));
      // The horizontal row reads left-to-right in the same map-depth order.
      for (var i = 1; i < buttons.length; i++) {
        expect(buttons[i].left, greaterThan(buttons[i - 1].right));
      }
      for (var i = 0; i < buttons.length; i++) {
        expect(buttons[i].width, greaterThanOrEqualTo(44 - .01));
        expect(buttons[i].height, greaterThanOrEqualTo(44 - .01));
        expect(buttons[i].bottom, lessThanOrEqualTo(rail.bottom + .01));
        for (var j = i + 1; j < buttons.length; j++) {
          expect(
            buttons[i].overlaps(buttons[j]),
            isFalse,
            reason: 'horizontal targets $i and $j overlap',
          );
        }
      }

      // The measured 360x640 worst case has only 108dp: the 44dp row still
      // leaves 64dp of clear band below it for the bottom-right cell.
      await _pumpMap(
        tester,
        _view(MiningSiteId.landingBasin),
        (_) {},
        size: const Size(390, 844),
        railTop: 181,
        railBottom: 289,
        railBelowBottom: 500,
      );
      final worstRail = tester.getRect(
        find.byKey(const Key('mining-depth-rail')),
      );
      expect(worstRail.top, 181);
      expect(worstRail.height, 44);
      expect(worstRail.bottom, lessThanOrEqualTo(289 - 44));

      // The horizontal arrangement keeps the same semantic and keyboard path.
      final handle = tester.ensureSemantics();
      expect(
        find.bySemanticsLabel(
          'Jump to Lodes band. Exhaust 2 pockets to dig deeper · 0/2',
        ),
        findsOneWidget,
      );
      expect(
        find.bySemanticsLabel(
          'Jump to Motherlode band. Exhaust 2 pockets to dig deeper · 0/2',
        ),
        findsOneWidget,
      );
      // The target widgets are the same shared focusable button used by the
      // dedicated keyboard test; the horizontal layout only changes position.
      expect(
        find.byKey(const Key('mining-depth-rail-button-motherlode')),
        findsOneWidget,
      );
      handle.dispose();
    },
  );

  testWidgets(
    'rail markers identify every band in map-depth order and navigate',
    (tester) async {
      const insets = EdgeInsets.fromLTRB(58, 100, 96, 196);
      await _pumpMap(
        tester,
        _view(MiningSiteId.landingBasin),
        (_) {},
        size: const Size(390, 844),
        viewportInsets: insets,
      );

      final order = _depthOrder();
      final buttons = [
        for (final band in order)
          tester.getRect(find.byKey(Key('mining-depth-rail-${band.name}'))),
      ];
      for (var i = 1; i < buttons.length; i++) {
        expect(
          buttons[i].top,
          greaterThan(buttons[i - 1].bottom),
          reason: '${order[i].name} must sit below ${order[i - 1].name}',
        );
      }

      final letters = <String>{};
      for (final band in const [
        MiningBand.pockets,
        MiningBand.seams,
        MiningBand.lodes,
      ]) {
        final marker = find.byKey(Key('mining-depth-marker-${band.name}'));
        expect(marker, findsOneWidget, reason: band.name);
        letters.add(tester.widget<Text>(marker).data!);
      }
      expect(letters, {'P', 'S', 'L'});
      expect(
        tester
            .widget<Icon>(
              find.byKey(const Key('mining-depth-marker-motherlode')),
            )
            .icon,
        Icons.auto_awesome,
      );

      final surface = _surfaceRect(tester);
      final scale = surface.width / miningGridSceneWidth;
      for (final band in order) {
        await tester.tap(find.byKey(Key('mining-depth-rail-${band.name}')));
        await tester.pump();
        expect(
          _position(tester).pixels,
          closeTo(
            math.min(
              band.labelRow * miningGridCellSize * scale,
              _position(tester).maxScrollExtent,
            ),
            .5,
          ),
          reason: '${band.name} rail target',
        );
      }
    },
  );

  testWidgets('reduced motion jumps the rail and hides the halo', (
    tester,
  ) async {
    await _pumpMap(
      tester,
      _view(MiningSiteId.landingBasin),
      (_) {},
      size: const Size(390, 844),
      viewportInsets: const EdgeInsets.fromLTRB(58, 100, 96, 196),
    );
    expect(find.byKey(const Key('mining-motherlode-halo')), findsNothing);

    final before = _position(tester).pixels;
    await tester.tap(find.byKey(const Key('mining-depth-rail-motherlode')));
    await tester.pump();
    final after = _position(tester).pixels;
    expect(after, isNot(before));
    expect(after, 0);
  });

  testWidgets('draws the 4x4 Motherlode and one halo on every site', (
    tester,
  ) async {
    for (final siteId in MiningSiteId.values) {
      await _pumpMap(tester, _view(siteId), (_) {}, reducedMotion: false);
      expect(
        find.byKey(const Key('mining-deposit-4-2-4')),
        findsOneWidget,
        reason: siteId.name,
      );
      expect(
        find.byKey(const Key('mining-motherlode-halo')),
        findsOneWidget,
        reason: siteId.name,
      );
      if (MiningVisuals.depositFramesFor(siteId) == null) {
        expect(
          find.byWidgetPredicate(
            (widget) =>
                widget is Image &&
                widget.image is AssetImage &&
                (widget.image as AssetImage).assetName ==
                    _content.site(siteId).depositAsset,
          ),
          findsWidgets,
          reason: siteId.name,
        );
      }
    }
  });

  testWidgets('depth rail only absorbs pointers on its four targets', (
    tester,
  ) async {
    final taps = <MiningGridCell>[];
    await _pumpMap(
      tester,
      _view(MiningSiteId.landingBasin),
      taps.add,
      size: const Size(390, 844),
      viewportInsets: const EdgeInsets.fromLTRB(58, 100, 96, 196),
    );

    final rail = tester.getRect(find.byKey(const Key('mining-depth-rail')));
    // The region beside the 44dp target column is pointer transparent: the
    // map gesture surface still resolves the cell below.
    await tester.tapAt(Offset(rail.left - 4, rail.top + 4));
    await tester.pump();
    expect(taps, hasLength(1));
  });

  test('paints a gold upgrade ring and keeps the cyan deploy fill', () {
    const deploy = MiningGridCell(1, 1);
    const upgrade = MiningGridCell(2, 1);
    final painter = MiningGridPainter(
      width: 4,
      height: 4,
      deployableCells: {deploy},
      upgradeableCells: {upgrade},
    );
    final canvas = _RecordingCanvas();
    painter.paint(canvas, const Size(224, 224));

    final fill = canvas.rects.singleWhere(
      (entry) => entry.$2.style == PaintingStyle.fill,
    );
    expect(fill.$1, const Rect.fromLTWH(56, 56, 56, 56));
    expect(
      fill.$2.color.toARGB32(),
      const Color.fromRGBO(83, 212, 232, .16).toARGB32(),
    );

    final ring = canvas.rects.singleWhere(
      (entry) => entry.$2.style == PaintingStyle.stroke,
    );
    expect(ring.$1, const Rect.fromLTWH(112, 56, 56, 56).deflate(1));
    expect(ring.$2.color.toARGB32(), 0xFFF5B44C);
    expect(ring.$2.strokeWidth, 2);
  });

  testWidgets('routes a chip tap through the existing map gesture surface', (
    tester,
  ) async {
    const cell = MiningGridCell(0, 14);
    final taps = <MiningGridCell>[];
    await _pumpMap(
      tester,
      _view(
        MiningSiteId.landingBasin,
        rigs: const [MiningRigPlacement(tier: RigTier.t1, cell: cell)],
      ),
      taps.add,
    );

    expect(
      find.descendant(
        of: find.byKey(const Key('mining-grid-surface')),
        matching: find.byType(GestureDetector),
      ),
      findsOneWidget,
    );
    await _revealCell(tester, cell);
    // Tap the rendered chip itself (its top 18px), not the cell centre.
    await tester.tapAt(tester.getCenter(find.byKey(_chipKey(cell))));
    await tester.pump();
    expect(taps.single, cell);
  });

  testWidgets('keeps top-anchored chips clear of mined 1x1 and 3x3 HP', (
    tester,
  ) async {
    // (0,19) mines the pocket above; (1,8) mines the 3x3 lode below.
    const oneByOneRig = MiningGridCell(0, 19);
    const threeByThreeRig = MiningGridCell(1, 8);
    final view = _view(
      MiningSiteId.landingBasin,
      content: _finiteContent,
      mines: minesAt({}, exhausted: {0, 1, 6, 7}),
      rigs: const [
        MiningRigPlacement(tier: RigTier.t1, cell: oneByOneRig),
        MiningRigPlacement(tier: RigTier.t1, cell: threeByThreeRig),
      ],
    );
    await _pumpMap(tester, view, (_) {});

    final surface = _surfaceRect(tester);
    final scale = _sceneScale(tester);
    final hpByRig = {
      oneByOneRig: const Key('mining-deposit-hp-0-20-1'),
      threeByThreeRig: const Key('mining-deposit-hp-0-9-3'),
    };
    for (final entry in hpByRig.entries) {
      final chip = tester.getRect(find.byKey(_chipKey(entry.key)));
      final hp = tester.getRect(find.byKey(entry.value));
      expect(
        chip.overlaps(hp),
        isFalse,
        reason: '${entry.key} chip $chip overlaps HP $hp',
      );
      expect(
        chip.left,
        closeTo(surface.left + entry.key.x * miningGridCellSize * scale, .5),
        reason: '${entry.key}',
      );
      expect(
        chip.top,
        closeTo(surface.top + entry.key.y * miningGridCellSize * scale, .5),
        reason: '${entry.key}',
      );
    }
  });

  testWidgets('caps a horizontal-rail HP shift at one cell from its deposit', (
    tester,
  ) async {
    final view = _view(
      MiningSiteId.landingBasin,
      content: _finiteContent,
      mines: minesAt(const {5: 30}),
    );
    await _pumpMap(
      tester,
      view,
      (_) {},
      size: const Size(390, 500),
      railTop: 420,
      railBottom: 470,
    );

    final hp = tester.getRect(
      find.byKey(const Key('mining-deposit-hp-11-20-1')),
    );
    final surface = _surfaceRect(tester);
    final scale = _sceneScale(tester);
    final cellWidth = miningGridCellSize * scale;
    final depositLeft = surface.left + 11 * cellWidth;
    final depositTop = surface.top + 20 * cellWidth;
    final deposit = Rect.fromLTWH(
      depositLeft,
      depositTop,
      cellWidth,
      cellWidth,
    );
    final rail = tester.getRect(
      find.byKey(const Key('mining-depth-rail-pockets')),
    );
    expect(
      rail.overlaps(deposit),
      isTrue,
      reason: 'test must exercise the horizontal-rail collision',
    );
    expect(
      hp.left,
      greaterThanOrEqualTo(depositLeft - cellWidth - .5),
      reason: 'HP $hp moved more than one cell left of deposit $deposit',
    );
  });

  testWidgets('keeps a horizontal-rail HP shift inside the centered scene', (
    tester,
  ) async {
    final view = _view(
      MiningSiteId.landingBasin,
      rigs: const [
        MiningRigPlacement(tier: RigTier.t1, cell: MiningGridCell(0, 21)),
      ],
    );
    await _pumpMap(
      tester,
      view,
      (_) {},
      size: const Size(770, 402),
      railTop: 390,
      railBottom: 402,
      railClearRight: 247,
    );
    final position = _position(tester);
    position.jumpTo(770);
    await tester.pump();

    final surface = _surfaceRect(tester);
    final scale = _sceneScale(tester);
    final cellWidth = miningGridCellSize * scale;
    final deposit = Rect.fromLTWH(
      surface.left,
      surface.top + 20 * cellWidth,
      cellWidth,
      cellWidth,
    );
    final motherlodeDisc = tester.getRect(
      find.byKey(const Key('mining-depth-disc-motherlode')),
    );
    expect(
      motherlodeDisc.overlaps(deposit),
      isTrue,
      reason:
          'test must exercise the horizontal-rail collision: '
          'disc $motherlodeDisc deposit $deposit',
    );
    final hp = tester.getRect(
      find.byKey(const Key('mining-deposit-hp-0-20-1')),
    );
    expect(
      hp.left,
      greaterThanOrEqualTo(surface.left - .01),
      reason: 'HP $hp leaves the centered scene $surface',
    );
    expect(
      hp.overlaps(motherlodeDisc),
      isFalse,
      reason: 'HP $hp overlaps painted disc $motherlodeDisc',
    );
  });

  testWidgets('keeps a horizontal-rail HP fallback out of bottom chrome', (
    tester,
  ) async {
    final content = MiningContentRegistry.stellarMining(
      maxMineHp: {
        MiningSiteId.landingBasin: {3: 40},
      },
    );
    final view = _view(
      MiningSiteId.landingBasin,
      content: content,
      mines: minesAt(const {3: 30}),
    );
    await _pumpMap(
      tester,
      view,
      (_) {},
      size: const Size(390, 500),
      viewportInsets: const EdgeInsets.only(top: 100, bottom: 100),
      railTop: 354,
      railBottom: 398,
      railBelowBottom: 390,
    );

    final position = _position(tester);
    final cellWidth = miningGridCellSize * _sceneScale(tester);
    final depositTop = _surfaceRect(tester).top + 20 * cellWidth;
    position.jumpTo(
      (position.pixels + depositTop - 350)
          .clamp(position.minScrollExtent, position.maxScrollExtent)
          .toDouble(),
    );
    await tester.pump();

    final hp = tester.getRect(
      find.byKey(const Key('mining-deposit-hp-7-20-1')),
    );
    final surface = _surfaceRect(tester);
    final deposit = Rect.fromLTWH(
      surface.left + 7 * cellWidth,
      surface.top + 20 * cellWidth,
      cellWidth,
      cellWidth,
    );
    final rail = tester.getRect(
      find.byKey(const Key('mining-depth-rail-lodes')),
    );
    expect(deposit.top, closeTo(350, .5));
    expect(
      rail.overlaps(deposit),
      isTrue,
      reason:
          'test must exercise the horizontal-rail collision: rail $rail deposit $deposit hp $hp',
    );
    expect(
      hp.bottom,
      lessThanOrEqualTo(400),
      reason: 'HP $hp enters the bottom viewport clearance',
    );
  });

  testWidgets('shows finite HP on a static site without an animated layer', (
    tester,
  ) async {
    final content = MiningContentRegistry.stellarMining(
      maxMineHp: {
        staticMiningSiteId: {0: 40},
      },
    );
    final view = _view(
      staticMiningSiteId,
      content: content,
      mines: minesAt({0: 30}),
    );
    await _pumpMap(tester, view, (_) {});

    expect(
      find.byKey(const Key('static-mining-grid-visual-layer')),
      findsOneWidget,
    );
    expect(
      tester
          .widget<Text>(
            find.descendant(
              of: find.byKey(const Key('mining-deposit-hp-0-20-1')),
              matching: find.byType(Text),
            ),
          )
          .data,
      '30/40',
    );
    expect(
      tester
          .widget<LinearProgressIndicator>(
            find.byKey(const Key('mining-deposit-hp-bar-0-20-1')),
          )
          .value,
      closeTo(.75, .001),
    );

    // A dry static deposit greys out, and refill removes the treatment.
    await _pumpMap(
      tester,
      _view(
        staticMiningSiteId,
        content: content,
        mines: minesAt({
          0: 0,
        }, refillAtUtc: _start.add(const Duration(hours: 1))),
      ),
      (_) {},
    );
    expect(
      find.byKey(const Key('static-deposit-exhausted-0-20-1')),
      findsOneWidget,
    );
    expect(
      tester
          .widget<Opacity>(
            find.byKey(const Key('static-deposit-exhausted-0-20-1')),
          )
          .opacity,
      .45,
    );

    await _pumpMap(tester, _view(staticMiningSiteId, content: content), (_) {});
    expect(
      find.byKey(const Key('static-deposit-exhausted-0-20-1')),
      findsNothing,
    );
  });

  testWidgets('shows real HP on surveyed finite mines and slots on unlimited', (
    tester,
  ) async {
    final view = _view(
      MiningSiteId.landingBasin,
      content: _finiteContent,
      // Shared open-Motherlode history with the pocket 0 HP override.
      mines: openMotherlodeHistory(
        _finiteContent.site(MiningSiteId.landingBasin),
      )..[0] = const MineProgress(remainingHp: 30, everExhausted: true),
      rigs: const [
        MiningRigPlacement(tier: RigTier.t1, cell: MiningGridCell(0, 19)),
      ],
    );
    await _pumpMap(tester, view, (_) {});

    expect(find.byKey(const Key('mining-deposit-hp-0-20-1')), findsOneWidget);
    expect(
      tester
          .widget<Text>(
            find.descendant(
              of: find.byKey(const Key('mining-deposit-hp-0-20-1')),
              matching: find.byType(Text),
            ),
          )
          .data,
      '30/40',
    );
    expect(
      tester
          .widget<LinearProgressIndicator>(
            find.byKey(const Key('mining-deposit-hp-bar-0-20-1')),
          )
          .value,
      closeTo(.75, .001),
    );
    expect(
      tester
          .widget<Text>(find.byKey(const Key('mining-deposit-slots-0-20-1')))
          .data,
      '1/1',
    );

    // The surveyed unlimited motherlode keeps its real slots but never shows
    // fabricated HP chrome; it states the authored never-dry rule instead.
    expect(
      tester
          .widget<Text>(find.byKey(const Key('mining-deposit-slots-4-2-4')))
          .data,
      'RIGS 0/4',
    );
    expect(find.byKey(const Key('mining-deposit-hp-4-2-4')), findsNothing);
    final unlimited = find.byKey(const Key('mining-deposit-unlimited-4-2-4'));
    expect(unlimited, findsOneWidget);
    expect(
      find.descendant(of: unlimited, matching: find.text('NEVER DRY')),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: unlimited,
        matching: find.byIcon(Icons.all_inclusive),
      ),
      findsOneWidget,
    );
  });

  testWidgets('formats Lunar and Io HP compactly on the normal map', (
    tester,
  ) async {
    // Lunar Frontier: pocket 480,000, lode 7.68M in the player-visible unit.
    await _pumpMap(
      tester,
      _view(
        MiningSiteId.frozenBasin,
        mines: minesAt({}, exhausted: {0, 1, 6, 7}),
      ),
      (_) {},
    );
    expect(
      tester
          .widget<Text>(
            find.descendant(
              of: find.byKey(const Key('mining-deposit-hp-0-20-1')),
              matching: find.byType(Text),
            ),
          )
          .data,
      '480K/480K',
    );
    expect(
      tester
          .widget<Text>(
            find.descendant(
              of: find.byKey(const Key('mining-deposit-hp-0-9-3')),
              matching: find.byType(Text),
            ),
          )
          .data,
      'HP 7.68M/7.68M',
    );

    // Io Frontier is a static site: the normal map reads its real 2.40B
    // pocket and 38.40B lode without assuming the animated layer.
    final ioView = _view(
      MiningSiteId.osmiumCaldera,
      mines: minesAt({}, exhausted: {0, 1, 6, 7}),
    );
    await _pumpMap(tester, ioView, (_) {});
    expect(
      MiningVisuals.depositFramesFor(MiningSiteId.osmiumCaldera),
      isNull,
      reason: 'Io must exercise the normal map chrome, not an animated layer',
    );
    expect(
      tester
          .widget<Text>(
            find.descendant(
              of: find.byKey(const Key('mining-deposit-hp-0-20-1')),
              matching: find.byType(Text),
            ),
          )
          .data,
      '2.40B/2.40B',
    );
    expect(
      tester
          .widget<Text>(
            find.descendant(
              of: find.byKey(const Key('mining-deposit-hp-0-9-3')),
              matching: find.byType(Text),
            ),
          )
          .data,
      'HP 38.40B/38.40B',
    );
    expect(
      tester
          .widget<Text>(find.byKey(const Key('mining-deposit-slots-0-9-3')))
          .data,
      'RIGS 0/3',
    );
    // Narrow phones keep the compact lode readout inside its 3x3 footprint.
    await _pumpMap(tester, ioView, (_) {}, size: const Size(360, 500));
    final lode = _surfaceRect(tester);
    final cell = lode.width / MiningContentRegistry.mineGridWidth;
    final hp = tester.getRect(find.byKey(const Key('mining-deposit-hp-0-9-3')));
    expect(
      Rect.fromLTWH(
        lode.left + 0 * cell,
        lode.top + 9 * cell,
        3 * cell,
        3 * cell,
      ).inflate(.01).contains(hp.topLeft),
      isTrue,
    );
    expect(
      tester
          .widget<Text>(
            find.descendant(
              of: find.byKey(const Key('mining-deposit-hp-0-9-3')),
              matching: find.byType(Text),
            ),
          )
          .data,
      'HP 38.40B/38.40B',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('fits DRY and its countdown inside both edge 1x1 footprints', (
    tester,
  ) async {
    final refillAt = _start.add(const Duration(hours: 1, minutes: 5));
    final view = _view(
      MiningSiteId.landingBasin,
      content: _finiteContent,
      mines: minesAt({0: 0, 5: 0}, refillAtUtc: refillAt),
    );
    await _pumpMap(tester, view, (_) {}, textScale: 1.3);

    for (final (x, y) in [(0, 20), (11, 20)]) {
      final suffix = '$x-$y-1';
      final footprint = Rect.fromLTWH(
        _surfaceRect(tester).left +
            x * miningGridCellSize * _sceneScale(tester),
        _surfaceRect(tester).top + y * miningGridCellSize * _sceneScale(tester),
        miningGridCellSize * _sceneScale(tester),
        miningGridCellSize * _sceneScale(tester),
      );
      final hp = tester.getRect(find.byKey(Key('mining-deposit-hp-$suffix')));
      expect(
        footprint.inflate(.01).contains(hp.topLeft),
        isTrue,
        reason: '$suffix HP $hp must stay inside $footprint',
      );
      expect(
        footprint.inflate(.01).contains(hp.bottomRight),
        isTrue,
        reason: '$suffix HP $hp must stay inside $footprint',
      );
      expect(
        tester
            .widget<Text>(find.byKey(Key('mining-deposit-refill-$suffix')))
            .data,
        'DRY 1H 05M',
      );
      expect(
        find.descendant(
          of: find.byKey(Key('mining-deposit-hp-$suffix')),
          matching: find.text('0/40'),
        ),
        findsOneWidget,
      );
      expect(
        tester
            .widget<LinearProgressIndicator>(
              find.byKey(Key('mining-deposit-hp-bar-$suffix')),
            )
            .value,
        0,
      );
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('keeps an idle rig chip and HP clear of the tier chip', (
    tester,
  ) async {
    const rigCell = MiningGridCell(0, 21);
    final view = _view(
      MiningSiteId.landingBasin,
      content: _finiteContent,
      mines: minesAt({0: 0}, refillAtUtc: _start.add(const Duration(hours: 1))),
      rigs: const [MiningRigPlacement(tier: RigTier.t1, cell: rigCell)],
    );
    await _pumpMap(tester, view, (_) {});

    final chip = tester.getRect(find.byKey(_chipKey(rigCell)));
    final idle = tester.getRect(find.byKey(const Key('mining-rig-idle-0-21')));
    final hp = tester.getRect(
      find.byKey(const Key('mining-deposit-hp-0-20-1')),
    );
    expect(idle.overlaps(chip), isFalse);
    expect(idle.top, greaterThanOrEqualTo(chip.bottom));
    final rigCellBottom =
        _surfaceRect(tester).top +
        (rigCell.y + 1) * miningGridCellSize * _sceneScale(tester);
    expect(idle.bottom, lessThanOrEqualTo(rigCellBottom));
    expect(hp.overlaps(chip), isFalse);

    // The IDLE badge never becomes an extra hit target or semantics node.
    final semantics = tester.ensureSemantics();
    expect(find.bySemanticsLabel('IDLE'), findsNothing);
    semantics.dispose();
  });

  testWidgets('reports true slots, HP, refill time and idle rig state', (
    tester,
  ) async {
    const rigCell = MiningGridCell(0, 21);
    final view = _view(
      MiningSiteId.landingBasin,
      content: _finiteContent,
      mines: minesAt({
        0: 0,
      }, refillAtUtc: _start.add(const Duration(hours: 1, minutes: 5))),
      rigs: const [MiningRigPlacement(tier: RigTier.t1, cell: rigCell)],
    );
    await _pumpMap(tester, view, (_) {});

    final semantics = tester.ensureSemantics();
    expect(
      find.bySemanticsLabel(
        RegExp(
          r'Gold resource 1x1, 1 miners, 0 of 1 slots free\. '
          r'Exhausted, refills in 1h 05m\.',
        ),
      ),
      findsOneWidget,
    );
    expect(
      find.bySemanticsLabel(RegExp(r'Idle until the mine refills\.')),
      findsOneWidget,
    );
    semantics.dispose();
  });

  testWidgets('positive HP that rounds to zero reads as a lower bound', (
    tester,
  ) async {
    final view = _view(
      MiningSiteId.landingBasin,
      content: _finiteContent,
      mines: minesAt({0: .01}),
    );
    await _pumpMap(tester, view, (_) {});

    expect(
      find.descendant(
        of: find.byKey(const Key('mining-deposit-hp-0-20-1')),
        matching: find.text('<0.1/40'),
      ),
      findsOneWidget,
    );
    final semantics = tester.ensureSemantics();
    expect(find.bySemanticsLabel(RegExp(r'HP <0\.1 of 40\.')), findsOneWidget);
    semantics.dispose();
  });

  testWidgets('passes taps through the shared deposit chrome', (tester) async {
    final taps = <MiningGridCell>[];
    final view = _view(
      MiningSiteId.landingBasin,
      content: _finiteContent,
      mines: minesAt({0: 30}),
      rigs: const [
        MiningRigPlacement(tier: RigTier.t1, cell: MiningGridCell(0, 19)),
      ],
    );
    await _pumpMap(tester, view, taps.add);
    await _revealCell(tester, const MiningGridCell(0, 19));

    final hp = tester.getRect(
      find.byKey(const Key('mining-deposit-hp-0-20-1')),
    );
    await tester.tapAt(hp.center);
    await tester.pump();
    expect(taps, orderedEquals(const [MiningGridCell(0, 20)]));
  });
  testWidgets('long press lifts a placed rig while a plain swipe scrolls', (
    tester,
  ) async {
    const cell = MiningGridCell(0, 14);
    for (final siteId in [MiningSiteId.landingBasin, staticMiningSiteId]) {
      final view = _view(
        siteId,
        rigs: const [MiningRigPlacement(tier: RigTier.t1, cell: cell)],
      );
      final harness = await _pumpDragMap(tester, view);
      final point = await _revealCell(tester, cell);
      harness.ended = null;
      final before = _position(tester).pixels;
      final delta = before > 0 ? const Offset(0, 60) : const Offset(0, -60);

      await tester.dragFrom(point, delta);
      await tester.pump();
      expect(_position(tester).pixels, isNot(before), reason: siteId.name);
      expect(
        harness.source,
        isNull,
        reason: 'a swipe never lifts the rig (${siteId.name})',
      );
      expect(
        harness.ended,
        isNull,
        reason: 'a swipe never completes a rig drag (${siteId.name})',
      );

      final lifted = await _revealCell(tester, cell);
      final gesture = await tester.startGesture(lifted, pointer: 55);
      await tester.pump(const Duration(milliseconds: 600));
      expect(harness.source, isNotNull, reason: siteId.name);
      expect(harness.source!.cell, cell);
      expect(harness.source!.tier, RigTier.t1);
      expect(harness.source!.pointer, 55);
      final source = harness.source!;
      final wrapper = tester.element(
        find.byKey(const Key('mining-rig-drag-0-14')),
      );
      final ghost = tester.element(
        find.byKey(const Key('mining-rig-drag-ghost')),
      );
      harness.refreshView(
        _view(
          siteId,
          rigs: const [MiningRigPlacement(tier: RigTier.t1, cell: cell)],
        ),
      );
      await tester.pump();
      expect(harness.source, same(source), reason: siteId.name);
      expect(
        tester.element(find.byKey(const Key('mining-rig-drag-0-14'))),
        same(wrapper),
        reason: 'the long-press wrapper keeps its identity across a refresh',
      );
      expect(
        tester.element(find.byKey(const Key('mining-rig-drag-ghost'))),
        same(ghost),
        reason: 'an unrelated refresh cannot rebuild the live avatar',
      );

      await gesture.cancel();
      await tester.pump();
      expect(harness.source, isNull);
      expect(harness.dropped, isEmpty);
    }
  });

  testWidgets('a busy site does not lift a placed rig or block its scroll', (
    tester,
  ) async {
    const cell = MiningGridCell(0, 14);
    final view = _view(
      MiningSiteId.landingBasin,
      rigs: const [MiningRigPlacement(tier: RigTier.t1, cell: cell)],
      isBusy: true,
    );
    final harness = await _pumpDragMap(tester, view);
    final point = await _revealCell(tester, cell);
    final before = _position(tester).pixels;
    final delta = before > 0 ? const Offset(0, 60) : const Offset(0, -60);

    final gesture = await tester.startGesture(point, pointer: 56);
    await tester.pump(const Duration(milliseconds: 600));
    expect(harness.source, isNull);
    for (var step = 0; step < 6; step++) {
      await gesture.moveBy(delta / 6);
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(harness.source, isNull);
    expect(harness.ended, isNull);
    expect(_position(tester).pixels, isNot(before));

    await gesture.up();
    await tester.pump();
  });

  testWidgets('a force-cancelled placed drag cannot move the next drag '
      'pointer', (tester) async {
    const first = MiningGridCell(0, 14);
    const second = MiningGridCell(1, 14);
    final positions = <Offset>[];
    final view = _view(
      MiningSiteId.landingBasin,
      rigs: const [
        MiningRigPlacement(tier: RigTier.t1, cell: first),
        MiningRigPlacement(tier: RigTier.t1, cell: second),
      ],
    );
    final harness = await _pumpDragMap(
      tester,
      view,
      onDragPointer: positions.add,
    );

    final stale = await _liftRig(tester, first, pointer: 71);
    expect(harness.source!.cell, first);
    await stale.moveBy(const Offset(8, 0));
    await tester.pump();
    expect(positions, isNotEmpty);

    harness.cancelDrag();
    await tester.pump();
    expect(harness.source, isNull);

    final active = await _liftRig(tester, second, pointer: 72);
    expect(harness.source!.cell, second);
    await active.moveBy(const Offset(8, 0));
    await tester.pump();
    final beforeStaleMove = positions.last;

    await stale.moveBy(const Offset(32, 0));
    await tester.pump();
    expect(positions.last, beforeStaleMove);

    await stale.cancel();
    await active.cancel();
    await tester.pump();
  });

  testWidgets('a placed rig that vanishes mid-drag releases its cell claim', (
    tester,
  ) async {
    const cell = MiningGridCell(0, 14);
    final view = _view(
      MiningSiteId.landingBasin,
      rigs: const [MiningRigPlacement(tier: RigTier.t1, cell: cell)],
    );
    final harness = await _pumpDragMap(tester, view);

    final gesture = await _liftRig(tester, cell, pointer: 81);
    expect(harness.source, isNotNull);

    // Rig disappears mid-drag (unmounting its Draggable) and shell cancels drag.
    harness.cancelDrag();
    harness.refreshView(_view(MiningSiteId.landingBasin, rigs: const []));
    await tester.pump();
    await gesture.up();
    await tester.pump();

    // Placing a rig back on the same cell must be draggable again.
    harness.refreshView(view);
    await tester.pump();
    final retry = await _liftRig(tester, cell, pointer: 82);
    expect(harness.source, isNotNull);
    expect(harness.source!.cell, cell);
    expect(harness.source!.pointer, 82);
    await retry.cancel();
    await tester.pump();
  });

  testWidgets('first long-press move updates before repaint advance the '
      'drag pointer', (tester) async {
    const cell = MiningGridCell(0, 14);
    final positions = <Offset>[];
    final view = _view(
      MiningSiteId.landingBasin,
      rigs: const [MiningRigPlacement(tier: RigTier.t1, cell: cell)],
    );
    await _pumpDragMap(tester, view, onDragPointer: positions.add);

    final point = await _revealCell(tester, cell);
    final gesture = await tester.startGesture(point, pointer: 83);
    // Fire the long-press timer without pumping a rebuild, then move before
    // widget.dragSource catches up.
    await tester.binding.delayed(const Duration(milliseconds: 600));
    await gesture.moveBy(const Offset(48, -24));
    expect(positions.last.dx, closeTo(point.dx + 48, 0.5));
    expect(positions.last.dy, closeTo(point.dy - 24, 0.5));

    await gesture.cancel();
    await tester.pump();
  });

  testWidgets('the grid target maps the scaled, scrolled pointer and rejects '
      'the rail', (tester) async {
    const cell = MiningGridCell(0, 14);
    const targetCell = MiningGridCell(1, 14);
    final view = _view(
      MiningSiteId.landingBasin,
      rigs: const [MiningRigPlacement(tier: RigTier.t1, cell: cell)],
    );
    final harness = await _pumpDragMap(tester, view);
    await _revealCell(tester, cell);
    expect(
      _surfaceRect(tester).width / miningGridSceneWidth,
      lessThan(1),
      reason: 'the 360dp map scales the 672dp scene',
    );
    expect(_position(tester).pixels, greaterThan(0));

    final surface = _surfaceRect(tester);
    final scale = surface.width / miningGridSceneWidth;
    final size = miningGridCellSize * scale;
    final targetRect = Rect.fromLTWH(
      surface.left + targetCell.x * size,
      surface.top + targetCell.y * size,
      size,
      size,
    );
    final offCentre = targetRect.topLeft + Offset(size * .25, size * .75);

    var gesture = await _liftRig(tester, cell, pointer: 61);
    expect(harness.source, isNotNull);
    await gesture.moveTo(offCentre);
    await tester.pump();
    expect(harness.hovered, targetCell);
    await gesture.up();
    await tester.pump();
    expect(harness.dropped, [targetCell]);
    expect(harness.source, isNull);

    // The rail's 44dp targets are action chrome even when the pointer falls
    // through to the map target.
    harness.ended = null;
    gesture = await _liftRig(tester, cell, pointer: 62);
    await gesture.moveTo(
      tester.getCenter(find.byKey(const Key('mining-depth-rail-seams'))),
    );
    await tester.pump();
    expect(harness.hovered, isNull);
    await gesture.up();
    await tester.pump();
    expect(harness.dropped, [targetCell]);
    expect(harness.ended, isNotNull);
    expect(harness.source, isNull);
  });

  testWidgets('a real release outside the scaled surface rejects without '
      'truncating into an edge cell', (tester) async {
    const cell = MiningGridCell(0, 14);
    final view = _view(
      MiningSiteId.landingBasin,
      rigs: const [MiningRigPlacement(tier: RigTier.t1, cell: cell)],
    );
    final harness = await _pumpDragMap(
      tester,
      view,
      size: const Size(760, 640),
    );
    await _revealCell(tester, cell);
    final map = _mapRect(tester);
    expect(
      _surfaceRect(tester).left,
      greaterThan(map.left + 8),
      reason: 'the wide viewport leaves a margin beside the 672dp scene',
    );

    final gesture = await _liftRig(tester, cell, pointer: 63);
    await gesture.moveTo(Offset(map.left + 4, map.center.dy));
    await tester.pump();
    expect(harness.hovered, isNull);
    await gesture.up();
    await tester.pump();
    expect(harness.dropped, isEmpty);
    expect(harness.ended, isNotNull);
  });

  testWidgets('paints legal move cells, the hovered outline and a placed '
      'source overlay', (tester) async {
    const cell = MiningGridCell(0, 14);
    final view = _view(
      MiningSiteId.landingBasin,
      rigs: const [MiningRigPlacement(tier: RigTier.t1, cell: cell)],
      mines: minesAt({}, exhausted: {0, 1, 6, 7}),
      movingFrom: cell,
    );
    final legal = view.movableCellsByRig[cell]!;
    expect(legal, isNotEmpty);
    await _pumpDragMap(tester, view, hoveredCell: legal.first);

    expect(find.byKey(const Key('mining-rig-source-0-14')), findsOneWidget);
    final painter =
        tester
                .widget<CustomPaint>(
                  find.descendant(
                    of: find.byKey(const Key('mining-grid-surface')),
                    matching: find.byWidgetPredicate(
                      (widget) =>
                          widget is CustomPaint &&
                          widget.painter is MiningGridPainter,
                    ),
                  ),
                )
                .painter
            as MiningGridPainter;
    expect(painter.moveCells, legal);
    expect(painter.hoveredCell, legal.first);

    // An occupied cell blocked by a different tier never paints an outline.
    final occupied = _view(
      MiningSiteId.landingBasin,
      rigs: const [
        MiningRigPlacement(tier: RigTier.t1, cell: cell),
        MiningRigPlacement(tier: RigTier.t2, cell: MiningGridCell(1, 14)),
      ],
      mines: minesAt({}, exhausted: {0, 1, 6, 7}),
      movingFrom: cell,
    );
    expect(
      occupied.movableCellsByRig[cell]!,
      isNot(contains(const MiningGridCell(1, 14))),
    );
    await _pumpDragMap(
      tester,
      occupied,
      hoveredCell: const MiningGridCell(1, 14),
    );
    final occupiedPainter =
        tester
                .widget<CustomPaint>(
                  find.descendant(
                    of: find.byKey(const Key('mining-grid-surface')),
                    matching: find.byWidgetPredicate(
                      (widget) =>
                          widget is CustomPaint &&
                          widget.painter is MiningGridPainter,
                    ),
                  ),
                )
                .painter
            as MiningGridPainter;
    expect(occupiedPainter.hoveredCell, isNull);
    expect(occupiedPainter.upgradeableCells, isEmpty);

    // A same-tier occupied cell is a legal merge: it rings and hovers gold.
    final mergeable = _view(
      MiningSiteId.landingBasin,
      rigs: const [
        MiningRigPlacement(tier: RigTier.t1, cell: cell),
        MiningRigPlacement(tier: RigTier.t1, cell: MiningGridCell(1, 14)),
      ],
      mines: minesAt({}, exhausted: {0, 1, 6, 7}),
      movingFrom: cell,
    );
    expect(
      mergeable.movableCellsByRig[cell]!,
      isNot(contains(const MiningGridCell(1, 14))),
    );
    await _pumpDragMap(
      tester,
      mergeable,
      hoveredCell: const MiningGridCell(1, 14),
    );
    final mergePainter =
        tester
                .widget<CustomPaint>(
                  find.descendant(
                    of: find.byKey(const Key('mining-grid-surface')),
                    matching: find.byWidgetPredicate(
                      (widget) =>
                          widget is CustomPaint &&
                          widget.painter is MiningGridPainter,
                    ),
                  ),
                )
                .painter
            as MiningGridPainter;
    expect(mergePainter.hoveredCell, const MiningGridCell(1, 14));
    expect(mergePainter.upgradeableCells, {const MiningGridCell(1, 14)});
  });

  testWidgets('per-rig move actions are legal-only and never replace onTap', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    const cell = MiningGridCell(0, 14);
    final moves = <(MiningGridCell, MiningGridCell)>[];
    final taps = <MiningGridCell>[];
    final fullDock = {for (final bay in DockBayId.values) bay: RigTier.t1};
    final view = _view(
      MiningSiteId.landingBasin,
      rigs: const [MiningRigPlacement(tier: RigTier.t1, cell: cell)],
      mines: minesAt({}, exhausted: {0, 1, 6, 7}),
      dockBays: fullDock,
    );
    expect(view.rigAt(cell)!.canRecall, isFalse);
    await _pumpDragMap(
      tester,
      view,
      onCellTap: taps.add,
      onRigMove: (from, to, _) => moves.add((from, to)),
    );
    await _revealCell(tester, cell);

    final nodeFinder = find.byKey(const Key('mining-rig-action-0-14'));
    final node = tester.widget<Semantics>(
      find.descendant(of: nodeFinder, matching: find.byType(Semantics)).first,
    );
    final actions = node.properties.customSemanticsActions!;
    final firstByDeposit = view.firstMoveCellByDeposit[cell]!;
    expect(actions, hasLength(firstByDeposit.length));
    expect(
      actions.keys.map((action) => action.label).toSet(),
      hasLength(actions.length),
      reason: 'one uniquely named action per other deposit',
    );
    expect(node.properties.enabled, isTrue);
    expect(
      node.properties.onTap,
      isNotNull,
      reason: 'blocked recall keeps its tap feedback',
    );
    expect(
      firstByDeposit,
      isNot(contains(view.rigAt(cell)!.target)),
      reason: 'the rig\'s own deposit adds no move action',
    );

    String moveLabel(MiningDepositDefinition deposit) {
      final site = _content.site(MiningSiteId.landingBasin);
      final band = bandForDeposit(deposit);
      final siblings = site.deposits
          .where((other) => other.size == deposit.size)
          .toList(growable: false);
      return siblings.length == 1
          ? 'Move to ${band.label}'
          : 'Move to ${band.label} ${siblings.indexOf(deposit) + 1}';
    }

    expect(
      actions.keys.map((action) => action.label),
      unorderedEquals([
        for (final deposit in firstByDeposit.keys) moveLabel(deposit),
      ]),
    );
    for (final entry in firstByDeposit.entries) {
      final action = actions.entries.singleWhere(
        (candidate) => candidate.key.label == moveLabel(entry.key),
      );
      moves.clear();
      action.value();
      await tester.pump();
      expect(moves.single, (cell, entry.value), reason: action.key.label);
    }

    final semanticsNode = tester.getSemantics(nodeFinder);
    semanticsNode.owner!.performAction(semanticsNode.id, SemanticsAction.tap);
    expect(taps.single, cell);

    // A selected dock rig, a busy site, or a live drag exposes no move actions.
    for (final state in [
      _view(
        MiningSiteId.landingBasin,
        rigs: const [MiningRigPlacement(tier: RigTier.t1, cell: cell)],
        mines: minesAt({}, exhausted: {0, 1, 6, 7}),
        selectedBayId: DockBayId.b1,
      ),
      _view(
        MiningSiteId.landingBasin,
        rigs: const [MiningRigPlacement(tier: RigTier.t1, cell: cell)],
        mines: minesAt({}, exhausted: {0, 1, 6, 7}),
        isBusy: true,
      ),
    ]) {
      await _pumpDragMap(tester, state, onRigMove: (_, _, _) {});
      await _revealCell(tester, cell);
      final actionNode = tester.widget<Semantics>(
        find
            .descendant(
              of: find.byKey(const Key('mining-rig-action-0-14')),
              matching: find.byType(Semantics),
            )
            .first,
      );
      expect(
        actionNode.properties.customSemanticsActions,
        isEmpty,
        reason: 'selected/busy ${state.selectedBayId} ${state.isBusy}',
      );
      expect(actionNode.properties.onTap, isNotNull);
    }

    final dragging = _view(
      MiningSiteId.landingBasin,
      rigs: const [MiningRigPlacement(tier: RigTier.t1, cell: cell)],
      mines: minesAt({}, exhausted: {0, 1, 6, 7}),
    );
    await _pumpDragMap(
      tester,
      dragging,
      initialSource: _dockSource(dragging),
      onRigMove: (_, _, _) {},
    );
    await _revealCell(tester, cell);
    final dragNode = tester.widget<Semantics>(
      find
          .descendant(
            of: find.byKey(const Key('mining-rig-action-0-14')),
            matching: find.byType(Semantics),
          )
          .first,
    );
    expect(
      dragNode.properties.customSemanticsActions,
      isEmpty,
      reason: 'a live drag exposes no move actions',
    );
    handle.dispose();
  });

  testWidgets('per-rig merge actions name legal targets and dispatch merge '
      'intent', (tester) async {
    final handle = tester.ensureSemantics();
    const source = MiningGridCell(0, 19);
    const pocketTarget = MiningGridCell(4, 19);
    const motherlodeTarget = MiningGridCell(3, 2);
    const differentTier = MiningGridCell(7, 19);
    const minesExhausted = {0, 1, 6, 7, 10, 11};
    final calls = <(MiningGridCell, MiningGridCell, MineSiteMoveAction)>[];
    final view = _view(
      MiningSiteId.landingBasin,
      rigs: const [
        MiningRigPlacement(tier: RigTier.t2, cell: source),
        MiningRigPlacement(tier: RigTier.t2, cell: pocketTarget),
        MiningRigPlacement(tier: RigTier.t2, cell: motherlodeTarget),
        MiningRigPlacement(tier: RigTier.t1, cell: differentTier),
      ],
      mines: minesAt({}, exhausted: minesExhausted),
    );
    expect(view.mergeCellsFor(source), {pocketTarget, motherlodeTarget});
    await _pumpDragMap(
      tester,
      view,
      onRigMove: (from, to, intent) => calls.add((from, to, intent)),
    );
    await _revealCell(tester, source);

    final nodeFinder = find.byKey(const Key('mining-rig-action-0-19'));
    final node = tester.widget<Semantics>(
      find.descendant(of: nodeFinder, matching: find.byType(Semantics)).first,
    );
    final actions = node.properties.customSemanticsActions!;
    final mergeActions = actions.entries
        .where((entry) => entry.key.label?.startsWith('Merge with ') ?? false)
        .toList();
    expect(
      mergeActions.map((entry) => entry.key.label),
      unorderedEquals([
        'Merge with T2 rig on Pockets 3',
        'Merge with T2 rig on Motherlode',
      ]),
    );

    mergeActions
        .singleWhere(
          (entry) => entry.key.label == 'Merge with T2 rig on Pockets 3',
        )
        .value();
    expect(calls.single, (source, pocketTarget, MineSiteMoveAction.merge));
    calls.clear();
    mergeActions
        .singleWhere(
          (entry) => entry.key.label == 'Merge with T2 rig on Motherlode',
        )
        .value();
    expect(calls.single, (source, motherlodeTarget, MineSiteMoveAction.merge));

    String moveLabel(MiningDepositDefinition deposit) {
      final site = _content.site(MiningSiteId.landingBasin);
      final band = bandForDeposit(deposit);
      final siblings = site.deposits
          .where((other) => other.size == deposit.size)
          .toList(growable: false);
      return siblings.length == 1
          ? 'Move to ${band.label}'
          : 'Move to ${band.label} ${siblings.indexOf(deposit) + 1}';
    }

    calls.clear();
    final moveEntry = view.firstMoveCellByDeposit[source]!.entries.first;
    actions.entries
        .singleWhere((entry) => entry.key.label == moveLabel(moveEntry.key))
        .value();
    expect(calls.single, (source, moveEntry.value, MineSiteMoveAction.move));

    // No merge action appears while a dock rig is selected, a drag is live,
    // or the controller is busy.
    const gatedRigs = [
      MiningRigPlacement(tier: RigTier.t2, cell: source),
      MiningRigPlacement(tier: RigTier.t2, cell: pocketTarget),
    ];
    Finder nodeFor() => find.byKey(const Key('mining-rig-action-0-19'));
    for (final gated in [
      _view(
        MiningSiteId.landingBasin,
        rigs: gatedRigs,
        mines: minesAt({}, exhausted: minesExhausted),
        selectedBayId: DockBayId.b1,
      ),
      _view(
        MiningSiteId.landingBasin,
        rigs: gatedRigs,
        mines: minesAt({}, exhausted: minesExhausted),
        isBusy: true,
      ),
    ]) {
      await _pumpDragMap(tester, gated, onRigMove: (_, _, _) {});
      await _revealCell(tester, source);
      final gatedNode = tester.widget<Semantics>(
        find.descendant(of: nodeFor(), matching: find.byType(Semantics)).first,
      );
      expect(
        gatedNode.properties.customSemanticsActions!.keys.where(
          (action) => action.label?.startsWith('Merge with') ?? false,
        ),
        isEmpty,
        reason: 'selected ${gated.selectedBayId} busy ${gated.isBusy}',
      );
    }

    final dragging = _view(
      MiningSiteId.landingBasin,
      rigs: gatedRigs,
      mines: minesAt({}, exhausted: minesExhausted),
    );
    await _pumpDragMap(
      tester,
      dragging,
      initialSource: _dockSource(dragging),
      onRigMove: (_, _, _) {},
    );
    await _revealCell(tester, source);
    final dragNode = tester.widget<Semantics>(
      find.descendant(of: nodeFor(), matching: find.byType(Semantics)).first,
    );
    expect(
      dragNode.properties.customSemanticsActions!.keys.where(
        (action) => action.label?.startsWith('Merge with') ?? false,
      ),
      isEmpty,
      reason: 'a live drag exposes no merge actions',
    );
    handle.dispose();
  });

  testWidgets('a placed merge alone keeps the rig semantics node enabled', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    final site = _content.site(MiningSiteId.landingBasin);
    final source = site.perimeterCellsByDeposit[site.deposits.last]!.first;
    final lode = site.deposits.firstWhere((deposit) => deposit.size == 3);
    final target = site.perimeterCellsByDeposit[lode]!.first;
    final fullDock = {for (final bay in DockBayId.values) bay: RigTier.t1};
    final view = _view(
      MiningSiteId.landingBasin,
      rigs: [
        MiningRigPlacement(tier: RigTier.t3, cell: source),
        MiningRigPlacement(tier: RigTier.t3, cell: target),
      ],
      storedAmount: 8000,
      dockBays: fullDock,
    );
    expect(view.rigAt(source)!.canRecall, isFalse);
    expect(view.firstMoveCellsFor(source), isEmpty);
    expect(view.mergeCellsFor(source), {target});
    await _pumpDragMap(tester, view, onRigMove: (_, _, _) {});
    await _revealCell(tester, source);

    final node = tester.widget<Semantics>(
      find
          .descendant(
            of: find.byKey(Key('mining-rig-action-${source.x}-${source.y}')),
            matching: find.byType(Semantics),
          )
          .first,
    );
    expect(node.properties.enabled, isTrue);
    expect(
      node.properties.customSemanticsActions!.keys.map(
        (action) => action.label,
      ),
      contains(startsWith('Merge with T3 rig')),
    );
    handle.dispose();
  });

  testWidgets('per-rig merge actions disambiguate two targets on one deposit', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    const source = MiningGridCell(0, 19);
    const firstTarget = MiningGridCell(0, 14);
    const secondTarget = MiningGridCell(1, 14);
    final calls = <(MiningGridCell, MiningGridCell, MineSiteMoveAction)>[];
    final view = _view(
      MiningSiteId.landingBasin,
      rigs: const [
        MiningRigPlacement(tier: RigTier.t2, cell: source),
        MiningRigPlacement(tier: RigTier.t2, cell: firstTarget),
        MiningRigPlacement(tier: RigTier.t2, cell: secondTarget),
      ],
      mines: minesAt({}, exhausted: {0, 1}),
    );
    expect(
      view.mergeCellsFor(source),
      unorderedEquals([firstTarget, secondTarget]),
    );
    await _pumpDragMap(
      tester,
      view,
      onRigMove: (from, to, intent) => calls.add((from, to, intent)),
    );
    await _revealCell(tester, source);

    final nodeFinder = find.byKey(const Key('mining-rig-action-0-19'));
    final node = tester.widget<Semantics>(
      find.descendant(of: nodeFinder, matching: find.byType(Semantics)).first,
    );
    final mergeActions = node.properties.customSemanticsActions!.entries
        .where((entry) => entry.key.label?.startsWith('Merge with ') ?? false)
        .toList();
    expect(
      mergeActions.map((entry) => entry.key.label),
      unorderedEquals([
        'Merge with T2 rig at (0,14) on Seams 1',
        'Merge with T2 rig at (1,14) on Seams 1',
      ]),
    );

    mergeActions
        .singleWhere(
          (entry) =>
              entry.key.label == 'Merge with T2 rig at (0,14) on Seams 1',
        )
        .value();
    expect(calls.single, (source, firstTarget, MineSiteMoveAction.merge));
    calls.clear();
    mergeActions
        .singleWhere(
          (entry) =>
              entry.key.label == 'Merge with T2 rig at (1,14) on Seams 1',
        )
        .value();
    expect(calls.single, (source, secondTarget, MineSiteMoveAction.merge));
    handle.dispose();
  });

  testWidgets('mounts a confirmed upgrade reward over its target cell only', (
    tester,
  ) async {
    const cell = MiningGridCell(0, 14);
    final view = _view(
      MiningSiteId.landingBasin,
      rigs: const [MiningRigPlacement(tier: RigTier.t2, cell: cell)],
    );
    await _pumpMap(
      tester,
      view,
      (_) {},
      mergeReward: const MiningMergeReward(
        sequence: 4,
        tier: RigTier.t3,
        cell: cell,
      ),
    );
    final reward = find.byKey(const Key('mining-merge-reward'));
    expect(reward, findsOneWidget);
    expect(find.text('T3!'), findsOneWidget);
    final surface = _surfaceRect(tester);
    final size = _sceneScale(tester) * miningGridCellSize;
    expect(
      tester.getTopLeft(reward).dx,
      closeTo(surface.left + cell.x * size, 1),
    );
    expect(
      tester.getTopLeft(reward).dy,
      closeTo(surface.top + cell.y * size, 1),
    );
    expect(
      find.descendant(of: reward, matching: find.byType(Image)),
      findsNothing,
      reason: 'this pump runs reduced motion',
    );

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    await _pumpMap(tester, view, (_) {});
    expect(reward, findsNothing, reason: 'no idle reward chrome');
  });
}

/// Records only rect paints: the grid painter's cell fills and upgrade ring.
class _RecordingCanvas implements ui.Canvas {
  final rects = <(Rect, Paint)>[];

  @override
  void drawRect(Rect rect, Paint paint) => rects.add((rect, paint));

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

Future<_DragMapHarnessState> _pumpDragMap(
  WidgetTester tester,
  MineSiteView view, {
  Size size = const Size(360, 640),
  MiningRigDragSource? initialSource,
  MiningGridCell? hoveredCell,
  Rect? upperHudHitRect,
  ValueChanged<MiningGridCell>? onCellTap,
  void Function(MiningGridCell, MiningGridCell, MineSiteMoveAction)? onRigMove,
  ValueChanged<Offset>? onDragPointer,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
  await tester.pumpWidget(
    MaterialApp(
      home: MediaQuery(
        data: const MediaQueryData(),
        child: _DragMapHarness(
          view: view,
          initialSource: initialSource,
          hoveredCell: hoveredCell,
          upperHudHitRect: upperHudHitRect,
          onCellTap: onCellTap,
          onRigMove: onRigMove,
          onDragPointer: onDragPointer,
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump();
  return tester.state<_DragMapHarnessState>(find.byType(_DragMapHarness));
}

/// Long-presses the placed rig at [cell] with a real gesture and returns it.
Future<TestGesture> _liftRig(
  WidgetTester tester,
  MiningGridCell cell, {
  int pointer = 55,
}) async {
  final point = await _revealCell(tester, cell);
  final gesture = await tester.startGesture(point, pointer: pointer);
  await tester.pump(const Duration(milliseconds: 600));
  return gesture;
}
