import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show FontLoader, rootBundle;
import 'package:flutter_test/flutter_test.dart';
import 'package:horologium/mining/fleet_dock_view.dart';
import 'package:horologium/mining/mine_site_view.dart';
import 'package:horologium/mining/mining_content.dart';
import 'package:horologium/mining/mining_grid.dart';
import 'package:horologium/mining/next_goal_view.dart';
import 'package:horologium/mining/star_map_view.dart';
import 'package:horologium/mining/mining_save_repository.dart';
import 'package:horologium/mining/mining_state.dart';
import 'package:horologium/mining/presentation/mine_site_screen.dart';
import 'package:horologium/mining/presentation/mining_visuals.dart';
import 'package:horologium/mining/presentation/site_deck_screen.dart';
import 'package:horologium/mining/presentation/star_map_screen.dart';
import 'package:horologium/mining/presentation/world_map_screen.dart';
import 'package:horologium/mining/site_deck_view.dart';
import 'package:horologium/mining/world_map_view.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/mining_grid_fixtures.dart';
import '../../support/mining_visual_frames.dart';
import '../../support/test_fonts.dart';

final _content = MiningContentRegistry.stellarMining();
final _now = DateTime.utc(2026, 8, 29, 12);

final _landing = _content.site(MiningSiteId.landingBasin);
final _deposits = _landing.deposits;

/// Indices where [openMotherlodeHistory] marks exhaustion, feeding the
/// set-based `_finiteState` helper.
final _openMotherlodeIndices = () {
  final history = openMotherlodeHistory(_landing);
  return <int>{
    for (var index = 0; index < history.length; index++)
      if (history[index].everExhausted) index,
  };
}();

/// E features the landing seam pair at x = 3 and x = 7: their readouts stay
/// clear of the landscape Sell hexagon (x 271-327) and cargo gauge, which the
/// x = 0/x = 10 seams' full-width readout bands would reach. The x = 0/x = 10
/// seams stay unlimited, so the frame still carries two ∞ NEVER DRY tags.
final _seamA = _deposits.firstWhere(
  (deposit) => deposit.size == 2 && deposit.x == 3,
);
final _seamB = _deposits.firstWhere(
  (deposit) => deposit.size == 2 && deposit.x == 7,
);

final _landingPocketA = _deposits.firstWhere(
  (deposit) => deposit.size == 1 && deposit.x == 2,
);
final _landingPocketB = _deposits.firstWhere(
  (deposit) => deposit.size == 1 && deposit.x == 4,
);

final _carbon = _content.site(MiningSiteId.carbonRidge);
final _carbonDeposits = _carbon.deposits;
final _pocketA = _carbonDeposits.firstWhere(
  (deposit) => deposit.size == 1 && deposit.x == 2,
);
final _pocketB = _carbonDeposits.firstWhere(
  (deposit) => deposit.size == 1 && deposit.x == 4,
);

/// Finite authored HP for the visible deposits so each frame reports distinct
/// HP and occupied slots.
final _finiteContent = MiningContentRegistry.stellarMining(
  maxMineHp: {
    MiningSiteId.landingBasin: {
      _deposits.indexOf(_landingPocketA): 40,
      _deposits.indexOf(_landingPocketB): 40,
      _deposits.indexOf(_seamA): 80,
      _deposits.indexOf(_seamB): 80,
    },
    MiningSiteId.carbonRidge: {
      _carbonDeposits.indexOf(_pocketA): 40,
      _carbonDeposits.indexOf(_pocketB): 40,
    },
  },
);

/// A legal perimeter cell directly below [deposit] at [offset] cells from its
/// left edge, so the rig and its readout stay in one unobstructed row band.
/// Reads the cached perimeter, so deeper bands work before the fixture opens
/// them through exhaustion history.
MiningGridCell _cellBelow(
  MiningSiteDefinition site,
  MiningDepositDefinition deposit,
  int offset,
) => site.perimeterCellsByDeposit[deposit]!.firstWhere(
  (cell) => cell.y == deposit.y + deposit.size && cell.x == deposit.x + offset,
);

/// A legal perimeter cell directly above [deposit] at [offset] cells from its
/// left edge; portrait pockets keep their idle chips above the below-grid rail.
MiningGridCell _cellAbove(
  MiningSiteDefinition site,
  MiningDepositDefinition deposit,
  int offset,
) => site.perimeterCellsByDeposit[deposit]!.firstWhere(
  (cell) => cell.y == deposit.y - 1 && cell.x == deposit.x + offset,
);

List<MiningRigPlacement> get _pocketRigs => [
  MiningRigPlacement(tier: RigTier.t1, cell: _cellAbove(_carbon, _pocketA, 0)),
  MiningRigPlacement(tier: RigTier.t1, cell: _cellAbove(_carbon, _pocketB, 0)),
];

List<MiningRigPlacement> get _landingPocketRigs => [
  MiningRigPlacement(
    tier: RigTier.t1,
    cell: _cellAbove(_landing, _landingPocketA, 0),
  ),
  MiningRigPlacement(
    tier: RigTier.t1,
    cell: _cellAbove(_landing, _landingPocketB, 0),
  ),
];

List<MiningRigPlacement> get _seamRigs => [
  MiningRigPlacement(tier: RigTier.t1, cell: _cellBelow(_landing, _seamA, 0)),
  MiningRigPlacement(tier: RigTier.t1, cell: _cellBelow(_landing, _seamB, 0)),
  MiningRigPlacement(tier: RigTier.t1, cell: _cellBelow(_landing, _seamB, 1)),
];

List<MineProgress> _mines(Map<int, double?> remainingHp, DateTime? refillAt) {
  final mines = [...MineProgress.pristineList];
  for (final entry in remainingHp.entries) {
    mines[entry.key] = MineProgress(
      remainingHp: entry.value,
      refillAtUtc: entry.value == 0 ? refillAt : null,
      everExhausted: entry.value == 0,
    );
  }
  return mines;
}

MiningSave _finiteState({
  required MiningSiteId siteId,
  required Map<int, double?> remainingHp,
  required double cargo,
  required List<MiningRigPlacement> rigs,
  DateTime? refillAt,
  bool commissioned = false,
  Set<int> exhaustedHistory = const {},
}) {
  final mines = _mines(remainingHp, refillAt);
  for (final index in exhaustedHistory) {
    if (remainingHp.containsKey(index)) continue;
    mines[index] = const MineProgress(everExhausted: true);
  }
  final initial = MiningSave.initial(nowUtc: _now);
  return initial.copyWith(
    sites: {
      ...initial.sites,
      siteId: initial.sites[siteId]!.copyWith(
        stage: MiningSiteStage.built,
        commissioned: commissioned,
        storedAmount: cargo,
        mines: mines,
        rigPlacements: rigs,
      ),
    },
  );
}

MiningSave _operationalState() {
  final motherlode = _deposits.last;
  // A commissioned site must have an open Motherlode, and its rig must sit on
  // a legal perimeter cell of that deposit; lower-band commissioning is not a
  // legal save shape.
  return _finiteState(
    siteId: MiningSiteId.landingBasin,
    remainingHp: const {},
    cargo: 20,
    rigs: [
      MiningRigPlacement(
        tier: RigTier.t2,
        cell: _landing.perimeterCellsByDeposit[motherlode]!.first,
      ),
    ],
    exhaustedHistory: _openMotherlodeIndices,
    commissioned: true,
  ).copyWith(cash: 2_000);
}

/// Frame E: two finite seams are worked while the two Landing Basin pockets
/// carry refilled exhaustion history, which is what opens the seam band.
MiningSave _frameEState(Map<int, double?> remainingHp) => _finiteState(
  siteId: MiningSiteId.landingBasin,
  remainingHp: remainingHp,
  cargo: 100,
  rigs: _seamRigs,
  exhaustedHistory: {
    _deposits.indexOf(_landingPocketA),
    _deposits.indexOf(_landingPocketB),
  },
);

/// Lunar held with Mars surveyed: the reviewed Star map golden state.
MiningSave _starMapState() {
  final initial = MiningSave.initial(nowUtc: _now);
  final sites = <MiningSiteId, SiteProgress>{...initial.sites};
  SiteProgress built({required bool commissioned}) => SiteProgress(
    stage: MiningSiteStage.built,
    commissioned: commissioned,
    storedAmount: 0,
    rigPlacements: const [],
  );
  for (final site in _content.planet(MiningPlanetId.homeworld).sites) {
    sites[site.id] = built(commissioned: true);
  }
  final lunarSites = _content.planet(MiningPlanetId.lunarFrontier).sites;
  for (var index = 0; index < lunarSites.length; index++) {
    sites[lunarSites[index].id] = built(commissioned: index < 2);
  }
  return initial.copyWith(
    cash: 8200000,
    technology: const TechnologyLevels(surveying: 5),
    unlockedPlanetIds: const {
      MiningPlanetId.homeworld,
      MiningPlanetId.lunarFrontier,
    },
    surveyedPlanetIds: const {MiningPlanetId.marsFrontier},
    activePlanetId: MiningPlanetId.lunarFrontier,
    sites: sites,
  );
}

/// Homeworld active with Landing Basin commissioned but unstaffed — its pin
/// carries the IDLE tag — beside a prospect and a site locked behind it:
/// the reviewed world-map golden state. Commissioning is only legal once
/// the Motherlode band is open, so the fixture carries the minimum
/// exhaustion history; with no rigs there is no cargo capacity, so no
/// cargo is stored.
MiningSave _worldMapState() {
  final initial = MiningSave.initial(nowUtc: _now);
  return initial.copyWith(
    cash: 412,
    sites: {
      ...initial.sites,
      MiningSiteId.landingBasin: initial.sites[MiningSiteId.landingBasin]!
          .copyWith(commissioned: true, mines: openMotherlodeHistory(_landing)),
    },
  );
}

Future<void> _pumpSurface(
  WidgetTester tester, {
  required Size size,
  required Widget child,
  bool settle = true,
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
      // The real shell wraps surfaces in Scaffold/Material, which installs the
      // theme's DefaultTextStyle. Without it, test text falls back to the
      // monospace test font and renders as rectangles in goldens.
      home: Material(type: MaterialType.transparency, child: child),
    ),
  );
  // Chrome tests never resolve app image assets; their assertions cover
  // layout, while pixel goldens stay Linux-only.
  if (!kIsWeb) {
    final context = tester.element(find.byType(MaterialApp));
    final images = tester.widgetList<Image>(find.byType(Image)).toList();
    await tester.runAsync(() async {
      for (final image in images) {
        await precacheImage(image.image, context);
      }
    });
  }
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump();
  }
}

Future<void> _pumpMineSite(
  WidgetTester tester, {
  required Size size,
  required MiningSave state,
  required MiningContentRegistry content,
  MiningSiteId siteId = MiningSiteId.landingBasin,
  int impactSequence = 0,
  bool settle = true,
}) => _pumpSurface(
  tester,
  size: size,
  settle: settle,
  child: MineSiteScreen(
    view: MineSiteView.from(
      state: state,
      content: content,
      siteId: siteId,
      selectedBayId: null,
      isBusy: false,
    ),
    fleetDock: FleetDockView.from(
      state: state,
      content: content,
      selectedBayId: null,
      isBusy: false,
    ),
    cash: state.cash,
    reducedMotion: true,
    impactSequence: impactSequence,
    onGridCellTap: (_) {},
    onBayTap: (_) {},
    onSpawnRig: () {},
    onBuildRig: (_) {},
    onSellCargo: () {},
    onBack: () {},
    onSettings: () {},
    onDestinationSelected: (_) {},
  ),
);

/// Scrolls scene [row] — fractional rows frame partway into a cell — to the
/// bottom edge of the fixed top chrome, so the deposit and its below-rig row
/// stay clear of cash/cargo/Back/rail.
Future<void> _frameSceneRow(WidgetTester tester, num row) async {
  final scrollable = find
      .descendant(
        of: find.byKey(const Key('mining-grid-scroll')),
        matching: find.byType(Scrollable),
      )
      .first;
  final position = tester.state<ScrollableState>(scrollable).position;
  final surface = tester.getRect(find.byKey(const Key('mining-grid-surface')));
  final cell = surface.height / MiningContentRegistry.mineGridHeight;
  final topChromeBottom = tester
      .getRect(find.byKey(const Key('mine-site-cargo')))
      .bottom;
  final delta = surface.top + row * cell - topChromeBottom;
  position.jumpTo(
    (position.pixels + delta)
        .clamp(position.minScrollExtent, position.maxScrollExtent)
        .toDouble(),
  );
  await tester.pump();
}

/// Fixed chrome rects that scene readouts must never overlap; shared by the
/// sweep helper and test E's unlimited-readout assertion.
const _fixedChromeKeys = [
  'mining-cash-chip',
  'mine-site-cargo',
  'mine-site-back',
  'mine-site-sell',
  'fleet-dock',
  'mine-site-toolbar',
  'mine-site-right-rail',
  'mining-bottom-navigation',
];

/// Every visible deposit/rig readout must stay clear of persistent fixed
/// chrome, the painted depth-rail markers, and — for slot labels — the rail's
/// full 44dp hit targets. Offscreen readouts are skipped.
void _expectReadoutsClearOfFixedChrome(WidgetTester tester, Size size) {
  final readouts = find.byWidgetPredicate((widget) {
    final key = widget.key;
    return key is ValueKey<String> &&
        (key.value.startsWith('mining-deposit-hp-') ||
            key.value.startsWith('mining-deposit-slots-') ||
            key.value.startsWith('mining-rig-idle-'));
  });
  final chrome = <(String, Rect)>[
    for (final key in _fixedChromeKeys)
      if (tester.any(find.byKey(Key(key))))
        (key, tester.getRect(find.byKey(Key(key)))),
  ];
  final markers = [
    for (final band in MiningBand.values)
      tester.getRect(find.byKey(Key('mining-depth-disc-${band.name}'))),
  ];
  final railHits = [
    for (final band in MiningBand.values)
      tester.getRect(find.byKey(Key('mining-depth-rail-${band.name}'))),
  ];
  for (final element in readouts.evaluate()) {
    final box = element.renderObject;
    if (box is! RenderBox || !box.hasSize) continue;
    final rect = MatrixUtils.transformRect(
      box.getTransformTo(null),
      Offset.zero & box.size,
    );
    if (rect.bottom <= 0 || rect.top >= size.height) continue;
    final readoutKey = (element.widget.key as ValueKey<String>).value;
    for (final (key, blocked) in chrome) {
      expect(
        rect.overlaps(blocked),
        isFalse,
        reason: 'readout $readoutKey $rect overlaps $key $blocked',
      );
    }
    for (final marker in markers) {
      expect(
        rect.overlaps(marker),
        isFalse,
        reason: 'readout $readoutKey $rect overlaps painted marker $marker',
      );
    }
    // A 360dp-wide column covers the right-edge pocket's whole footprint, so
    // there only the painted marker (checked above) must stay clear.
    if (readoutKey.startsWith('mining-deposit-slots-') && size.width > 360) {
      for (final target in railHits) {
        expect(
          rect.overlaps(target),
          isFalse,
          reason: 'slot $readoutKey $rect overlaps rail hit target $target',
        );
      }
    }
  }
}

void main() {
  setUpAll(() async {
    if (kIsWeb) return;
    await loadProductionTestFonts();
    // Icons need the generated MaterialIcons asset; the test runner otherwise
    // substitutes the monospace test font and paints solid squares.
    final icons = FontLoader('MaterialIcons')
      ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
    await icons.load();
  });

  testWidgets('golden surface installs the production text theme', (
    tester,
  ) async {
    await _pumpSurface(
      tester,
      size: const Size(200, 100),
      child: Builder(
        builder: (context) => const Center(
          child: Text('HP 30/40', style: TextStyle(fontSize: 10)),
        ),
      ),
    );
    final text = find.text('HP 30/40');
    final effective = DefaultTextStyle.of(
      tester.element(text),
    ).style.merge(tester.widget<Text>(text).style);
    expect(
      effective.fontFamily,
      'Orbitron',
      reason: 'golden text must not fall back to the monospace test font',
    );
  });

  // Frame C: an open, commissioned Motherlode on production content, with
  // no HP on the unlimited deposit. Verified on the pinned Linux x64 renderer.
  for (final size in [const Size(430, 932), const Size(874, 402)]) {
    testWidgets(
      'Mine Site ${size.width.toInt()}x${size.height.toInt()} visual contract',
      (tester) async {
        await _pumpMineSite(
          tester,
          size: size,
          state: _operationalState(),
          content: _content,
        );

        await expectLater(
          find.byType(MineSiteScreen),
          matchesGoldenFile(
            'goldens/mine_site_${size.width.toInt()}x${size.height.toInt()}.png',
          ),
        );
      },
      skip: kIsWeb || !Platform.isLinux,
    );
  }

  // Frame A: fresh Landing Basin at entry on production content, so the six
  // open pockets carry the real 600 HP and the deeper bands keep 0/2 locks.
  testWidgets('A: fresh Landing Basin pockets at production HP', (
    tester,
  ) async {
    await _pumpMineSite(
      tester,
      size: const Size(430, 932),
      state: MiningSave.initial(nowUtc: _now),
      content: _content,
    );
    await _frameSceneRow(tester, _landingPocketA.y);
    _expectReadoutsClearOfFixedChrome(tester, const Size(430, 932));
    expect(find.text('600/600'), findsWidgets);
    expect(
      find.text('Exhaust 2 pockets to dig deeper · 0/2'),
      findsNWidgets(3),
      reason: 'a fresh site keeps every deeper band at depth 1/4',
    );
    expect(find.byKey(const Key('mining-band-lock-lodes')), findsOneWidget);
    if (!kIsWeb && Platform.isLinux) {
      await expectLater(
        find.byType(MineSiteScreen),
        matchesGoldenFile('goldens/fresh_a_landing_basin_430x932.png'),
      );
    }
  });

  // HPA-1241 frames E/F/H use finite authored HP on the visible seam/pocket
  // rows; the map geometry is the merged 12x22 field, not the mockup's pre-map
  // layout. Rows are framed to the fixed chrome bottom so rigs and readouts
  // are not cropped or covered.
  testWidgets('E fixture keeps two legal finite pocket exhaustion histories', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final pocketIndices = [
      _deposits.indexOf(_landingPocketA),
      _deposits.indexOf(_landingPocketB),
    ];
    for (final index in pocketIndices) {
      expect(
        _finiteContent.maxMineHp(MiningSiteId.landingBasin, index),
        isNotNull,
        reason: 'everExhausted history must sit on an authored finite mine',
      );
    }
    final state = _frameEState({
      _deposits.indexOf(_seamA): 80,
      _deposits.indexOf(_seamB): 80,
    });
    // Round-trip through the real strict reader: an illegal mixed-band,
    // unlimited-history or commissioning fixture would recover fresh instead.
    final repository = MiningSaveRepository(content: _finiteContent);
    await repository.save(state);
    final loaded = await repository.load(nowUtc: _now);
    expect(loaded.recoveredFromInvalidSave, isFalse);
    final mines = loaded.state.sites[MiningSiteId.landingBasin]!.mines;
    for (final index in pocketIndices) {
      expect(mines[index].everExhausted, isTrue);
      expect(mines[index].remainingHp, isNull);
    }
    final view = MineSiteView.from(
      state: loaded.state,
      content: _finiteContent,
      siteId: MiningSiteId.landingBasin,
      selectedBayId: null,
      isBusy: false,
    );
    expect(view.openBands, 2, reason: 'the two pockets open the seam band');
    expect(view.deposits.where((deposit) => deposit.isOpen).length, 10);
  });

  testWidgets('E: two working finite mines, HP and occupied slots', (
    tester,
  ) async {
    await warmDepositFrames(tester, MiningDepositFrames.gold);
    await _pumpMineSite(
      tester,
      size: const Size(874, 402),
      state: _frameEState({
        _deposits.indexOf(_seamA): 80,
        _deposits.indexOf(_seamB): 80,
      }),
      content: _finiteContent,
    );
    // Framed 0.02 cells above the plain seam row (rig row top 239.1, cell
    // bottoms 295.1): the rig row's cells start at x 217, beside — never
    // under — the painted disc column (x ≤ 193) and the cash chip, and the
    // seam readouts tuck into the band below the cargo gauge: slots labels
    // at 129.1-139.1 (cargo bottom 126), HP/NEVER DRY bands at 221.1-237.1,
    // 2.9px above the Sell hexagon (top 240) and 7.9px above the discs. The
    // pocket band scrolls fully offscreen (readout tops ≥ 413), which is the
    // only offset family where every readout clears every fixed rect.
    await _frameSceneRow(tester, _seamA.y - 0.02);
    _expectReadoutsClearOfFixedChrome(tester, const Size(874, 402));
    await _pumpMineSite(
      tester,
      size: const Size(874, 402),
      state: _frameEState({
        _deposits.indexOf(_seamA): 70,
        _deposits.indexOf(_seamB): 40,
      }),
      content: _finiteContent,
      impactSequence: 1,
      settle: false,
    );
    await tester.pump(const Duration(milliseconds: 470));
    _expectReadoutsClearOfFixedChrome(tester, const Size(874, 402));
    // The captured frame proves two distinct per-deposit damage labels.
    expect(
      find.byKey(
        Key(
          'landing-basin-damage-'
          '${_cellBelow(_landing, _seamA, 0).x}-${_cellBelow(_landing, _seamA, 0).y}',
        ),
      ),
      findsOneWidget,
    );
    expect(find.text('-10'), findsWidgets);
    expect(find.text('-20'), findsWidgets);
    final railMarkers = [
      for (final band in MiningBand.values)
        tester.getRect(find.byKey(Key('mining-depth-disc-${band.name}'))),
    ];
    const frameSize = Size(874, 402);
    final chromeRects = <(String, Rect)>[
      for (final key in _fixedChromeKeys)
        if (tester.any(find.byKey(Key(key))))
          (key, tester.getRect(find.byKey(Key(key)))),
    ];
    // Featured-seam readouts, damage labels and painted rig chips must be
    // completely inside the frame and clear of every fixed chrome rect and
    // painted marker — stricter than _expectReadoutsClearOfFixedChrome, which
    // skips fully offscreen readouts and never sees chips or damage labels.
    void expectFrameClear(Rect rect, String name) {
      expect(
        rect.left >= 0 &&
            rect.top >= 0 &&
            rect.right <= frameSize.width &&
            rect.bottom <= frameSize.height,
        isTrue,
        reason: '$name $rect must be fully inside $frameSize',
      );
      for (final (key, blocked) in chromeRects) {
        expect(
          rect.overlaps(blocked),
          isFalse,
          reason: '$name $rect overlaps $key $blocked',
        );
      }
      for (final marker in railMarkers) {
        expect(
          rect.overlaps(marker),
          isFalse,
          reason: '$name $rect overlaps rail marker $marker',
        );
      }
    }

    final surface = tester.getRect(
      find.byKey(const Key('mining-grid-surface')),
    );
    final rigCellSize = surface.height / MiningContentRegistry.mineGridHeight;
    for (final (deposit, cells) in [
      (_seamA, [_cellBelow(_landing, _seamA, 0)]),
      (
        _seamB,
        [_cellBelow(_landing, _seamB, 0), _cellBelow(_landing, _seamB, 1)],
      ),
    ]) {
      final slots = tester.getRect(
        find.byKey(
          Key('mining-deposit-slots-${deposit.x}-${deposit.y}-${deposit.size}'),
        ),
      );
      expectFrameClear(
        slots,
        'slots readout of seam ${deposit.x}-${deposit.y}',
      );
      final hp = tester.getRect(
        find.byKey(
          Key('mining-deposit-hp-${deposit.x}-${deposit.y}-${deposit.size}'),
        ),
      );
      expectFrameClear(hp, 'HP readout of seam ${deposit.x}-${deposit.y}');
      for (final cell in cells) {
        final label = tester.getRect(
          find.byKey(Key('landing-basin-damage-${cell.x}-${cell.y}')),
        );
        expectFrameClear(label, 'damage label ${cell.x}-${cell.y}');
        expect(
          label.overlaps(hp),
          isFalse,
          reason: 'damage $label must not cross HP $hp',
        );
        for (final marker in railMarkers) {
          expect(
            label.overlaps(marker),
            isFalse,
            reason: 'damage $label must not cross rail marker $marker',
          );
        }
        final wrapper = tester.getRect(
          find.byKey(Key('mining-rig-chip-${cell.x}-${cell.y}')),
        );
        // Measure the painted tier chip, not the transparent full-cell
        // wrapper the FittedBox centers it in.
        final chip = tester.getRect(
          find.descendant(
            of: find.byKey(Key('mining-rig-chip-${cell.x}-${cell.y}')),
            matching: find.byWidgetPredicate(
              (widget) => widget is Container && widget.decoration != null,
            ),
          ),
        );
        expectFrameClear(chip, 'tier chip of rig cell ${cell.x}-${cell.y}');
        final cellRect = wrapper.topLeft & Size(rigCellSize, rigCellSize);
        for (final marker in railMarkers) {
          expect(
            cellRect.overlaps(marker),
            isFalse,
            reason: 'rig cell $cellRect must not cross rail marker $marker',
          );
        }
      }
    }
    // _expectReadoutsClearOfFixedChrome only covers HP/slots/idle keys, so
    // the unlimited seams' NEVER DRY tags — complete in the pre-fix baseline
    // — need their own clearance and completeness assertions on the captured
    // frame; the round-3 framing exists precisely to keep them out of Sell.
    final unlimitedSeams = [
      for (final deposit in _deposits)
        if (deposit.size == 2 && deposit != _seamA && deposit != _seamB)
          deposit,
    ];
    for (final deposit in unlimitedSeams) {
      final tag = tester.getRect(
        find.byKey(
          Key(
            'mining-deposit-unlimited-'
            '${deposit.x}-${deposit.y}-${deposit.size}',
          ),
        ),
      );
      expect(
        tag.left >= 0 &&
            tag.top >= 0 &&
            tag.right <= frameSize.width &&
            tag.bottom <= frameSize.height,
        isTrue,
        reason:
            'unlimited tag $tag of ${deposit.x}-${deposit.y} must be fully visible',
      );
      for (final (key, blocked) in chromeRects) {
        expect(
          tag.overlaps(blocked),
          isFalse,
          reason:
              'unlimited tag $tag of ${deposit.x}-${deposit.y} '
              'overlaps $key $blocked',
        );
      }
      for (final marker in railMarkers) {
        expect(
          tag.overlaps(marker),
          isFalse,
          reason:
              'unlimited tag $tag of ${deposit.x}-${deposit.y} '
              'overlaps rail marker $marker',
        );
      }
    }
    await expectLater(
      find.byType(MineSiteScreen),
      matchesGoldenFile('goldens/exhaustion_e_landscape_874x402.png'),
    );
  }, skip: kIsWeb || !Platform.isLinux);

  testWidgets('F: one dry idle mine beside a working mine', (tester) async {
    await _pumpMineSite(
      tester,
      size: const Size(430, 932),
      siteId: MiningSiteId.carbonRidge,
      state: _finiteState(
        siteId: MiningSiteId.carbonRidge,
        remainingHp: {
          _carbonDeposits.indexOf(_pocketA): 0,
          _carbonDeposits.indexOf(_pocketB): 40,
        },
        cargo: 50,
        rigs: _pocketRigs,
        refillAt: _now.add(const Duration(hours: 1, minutes: 5)),
      ),
      content: _finiteContent,
    );
    await _frameSceneRow(tester, _pocketA.y);
    _expectReadoutsClearOfFixedChrome(tester, const Size(430, 932));
    await expectLater(
      find.byType(MineSiteScreen),
      matchesGoldenFile('goldens/exhaustion_f_dry_idle_430x932.png'),
    );
  }, skip: kIsWeb || !Platform.isLinux);

  testWidgets('F narrow: dry idle mine at 360 dp', (tester) async {
    await _pumpMineSite(
      tester,
      size: const Size(360, 640),
      siteId: MiningSiteId.carbonRidge,
      state: _finiteState(
        siteId: MiningSiteId.carbonRidge,
        remainingHp: {
          _carbonDeposits.indexOf(_pocketA): 0,
          _carbonDeposits.indexOf(_pocketB): 40,
        },
        cargo: 50,
        rigs: _pocketRigs,
        refillAt: _now.add(const Duration(hours: 1, minutes: 5)),
      ),
      content: _finiteContent,
    );
    await _frameSceneRow(tester, _pocketA.y);
    _expectReadoutsClearOfFixedChrome(tester, const Size(360, 640));
    await expectLater(
      find.byType(MineSiteScreen),
      matchesGoldenFile('goldens/exhaustion_f_dry_idle_360x640.png'),
    );
  }, skip: kIsWeb || !Platform.isLinux);

  testWidgets('G: Site Deck dry/idle warning', (tester) async {
    final state = _finiteState(
      siteId: MiningSiteId.landingBasin,
      remainingHp: {
        _deposits.indexOf(_landingPocketA): 0,
        _deposits.indexOf(_landingPocketB): 40,
      },
      cargo: 40,
      rigs: _landingPocketRigs,
      refillAt: _now.add(const Duration(hours: 1, minutes: 5)),
    );
    await _pumpSurface(
      tester,
      size: const Size(430, 932),
      child: SiteDeckScreen(
        view: SiteDeckView.from(
          state: state,
          content: _finiteContent,
          isBusy: false,
        ),
        cash: state.cash,
        onEnterSite: (_) {},
        onSurveySite: (_) {},
        onBuildSite: (_) {},
        onSellCargo: () {},
        onShowWorldMap: () {},
        onDestinationSelected: (_) {},
      ),
    );
    await expectLater(
      find.byType(SiteDeckScreen),
      matchesGoldenFile('goldens/exhaustion_g_site_deck_430x932.png'),
    );
  }, skip: kIsWeb || !Platform.isLinux);

  testWidgets('H: restored HP and active art after refill', (tester) async {
    await _pumpMineSite(
      tester,
      size: const Size(430, 932),
      siteId: MiningSiteId.carbonRidge,
      state: _finiteState(
        siteId: MiningSiteId.carbonRidge,
        remainingHp: {
          _carbonDeposits.indexOf(_pocketA): 40,
          _carbonDeposits.indexOf(_pocketB): 40,
        },
        cargo: 100,
        rigs: _pocketRigs,
      ),
      content: _finiteContent,
    );
    await _frameSceneRow(tester, _pocketA.y);
    _expectReadoutsClearOfFixedChrome(tester, const Size(430, 932));
    await expectLater(
      find.byType(MineSiteScreen),
      matchesGoldenFile('goldens/exhaustion_h_restored_430x932.png'),
    );
  }, skip: kIsWeb || !Platform.isLinux);

  testWidgets(
    'Star map portrait visual contract',
    (tester) async {
      final state = _starMapState();
      await _pumpSurface(
        tester,
        size: const Size(430, 932),
        child: StarMapScreen(
          view: StarMapView.from(state: state, content: _content),
          content: _content,
          cash: state.cash,
          onSurvey: (_) {},
          onUnlock: (_) {},
          onTravel: (_) {},
          onRelaunch: () {},
        ),
      );

      await expectLater(
        find.byType(StarMapScreen),
        matchesGoldenFile('goldens/star_map_430x932.png'),
      );
    },
    skip:
        kIsWeb || !Platform.isLinux || !Platform.version.contains('linux_x64'),
  );

  for (final size in const [Size(430, 932), Size(874, 402)]) {
    testWidgets(
      'World map ${size.width.toInt()}x${size.height.toInt()} visual contract',
      (tester) async {
        final state = _worldMapState();
        final deck = SiteDeckView.from(
          state: state,
          content: _content,
          isBusy: false,
        );
        await _pumpSurface(
          tester,
          size: size,
          child: WorldMapScreen(
            view: deck,
            cash: state.cash,
            onEnterSite: (_) {},
            onSurveySite: (_) {},
            onBuildSite: (_) {},
            onSellCargo: () {},
            onShowSiteDeck: () {},
            onDestinationSelected: (_) {},
            nextGoal: MiningNextGoalView.from(
              state: state,
              content: _content,
              sellableValue: deck.sale.projectedValue,
            ),
            onGoalSelected: (_) {},
            reducedMotion: true,
          ),
        );

        await expectLater(
          find.byType(WorldMapScreen),
          matchesGoldenFile(
            'goldens/world_map_${size.width.toInt()}x${size.height.toInt()}.png',
          ),
        );
      },
      skip:
          kIsWeb ||
          !Platform.isLinux ||
          !Platform.version.contains('linux_x64'),
    );
  }

  // The golden fixture must be a save the strict decoder accepts as-is —
  // not a state the repository would reject or normalize away — and the
  // pin it paints must carry the IDLE tag the frame was reviewed for.
  test('world map fixture round-trips the strict save decoder', () {
    final state = _worldMapState();
    final decoded = MiningSaveRepository(
      content: _content,
    ).decodeForTesting(jsonEncode(state.toJson()));
    expect(decoded, state);

    final deck = SiteDeckView.from(
      state: decoded,
      content: _content,
      isBusy: false,
    );
    final pin = WorldMapView.from(
      deck,
    ).pins.firstWhere((pin) => pin.id == MiningSiteId.landingBasin);
    expect(pin.state, WorldMapPinState.commissioned);
    expect(pin.alert, WorldMapPinAlert.idle);
  });
}
