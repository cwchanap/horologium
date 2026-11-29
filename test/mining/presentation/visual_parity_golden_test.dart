import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show FontLoader;
import 'package:flutter_test/flutter_test.dart';
import 'package:horologium/mining/fleet_dock_view.dart';
import 'package:horologium/mining/mine_site_view.dart';
import 'package:horologium/mining/mining_content.dart';
import 'package:horologium/mining/mining_grid.dart';
import 'package:horologium/mining/mining_progression_views.dart';
import 'package:horologium/mining/mining_state.dart';
import 'package:horologium/mining/presentation/mine_site_screen.dart';
import 'package:horologium/mining/presentation/site_deck_screen.dart';
import 'package:horologium/mining/presentation/stellar_map_screen.dart';
import 'package:horologium/mining/site_deck_view.dart';

import '../../support/mining_grid_fixtures.dart';

final _content = MiningContentRegistry.stellarMining();
final _now = DateTime.utc(2026, 8, 29, 12);

/// Finite authored HP for the two 3x3 lodes shown by the exhaustion frames,
/// so each mine reports different HP and occupied slot counts.
final _finiteContent = MiningContentRegistry.stellarMining(
  maxMineHp: {
    MiningSiteId.landingBasin: {7: 120, 8: 240},
  },
);

final _landing = _content.site(MiningSiteId.landingBasin);
final _lodeA = _landing.deposits.firstWhere(
  (deposit) => deposit.size == 3 && deposit.x == 0,
);
final _lodeB = _landing.deposits.firstWhere(
  (deposit) => deposit.size == 3 && deposit.x > 0,
);

List<MiningGridCell> _cellsFor(
  MiningDepositDefinition deposit, {
  int count = 1,
}) => deployableMiningCells(_landing, surveyingLevel: 1)
    .where(
      (cell) =>
          uniqueAdjacentDeposit(deposits: _landing.deposits, cell: cell) ==
          deposit,
    )
    .take(count)
    .toList();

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
  required Map<int, double?> remainingHp,
  required double cargo,
  DateTime? refillAt,
}) {
  final initial = MiningSave.initial(nowUtc: _now);
  return initial.copyWith(
    technology: const TechnologyLevels(surveying: 1),
    sites: {
      ...initial.sites,
      MiningSiteId.landingBasin: initial.sites[MiningSiteId.landingBasin]!
          .copyWith(
            commissioned: true,
            storedAmount: cargo,
            mines: _mines(remainingHp, refillAt),
            rigPlacements: [
              MiningRigPlacement(
                tier: RigTier.t1,
                cell: _cellsFor(_lodeA).first,
              ),
              for (final cell in _cellsFor(_lodeB, count: 2))
                MiningRigPlacement(tier: RigTier.t1, cell: cell),
            ],
          ),
    },
  );
}

MiningSave _operationalState() {
  final initial = MiningSave.initial(nowUtc: _now);
  return initial.copyWith(
    cash: 2_000,
    sites: {
      ...initial.sites,
      MiningSiteId.landingBasin: SiteProgress(
        unlocked: true,
        commissioned: true,
        storedAmount: 20,
        rigPlacements: [
          MiningRigPlacement(
            tier: RigTier.t2,
            cell: const MiningGridCell(0, 14),
          ),
        ],
      ),
    },
  );
}

Future<void> _pumpSurface(
  WidgetTester tester, {
  required Size size,
  required Widget child,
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
      home: child,
    ),
  );
  final context = tester.element(find.byType(MaterialApp));
  final images = tester.widgetList<Image>(find.byType(Image)).toList();
  await tester.runAsync(() async {
    for (final image in images) {
      await precacheImage(image.image, context);
    }
  });
  await tester.pumpAndSettle();
}

Future<void> _pumpMineSite(
  WidgetTester tester, {
  required Size size,
  required MiningSave state,
  required MiningContentRegistry content,
}) => _pumpSurface(
  tester,
  size: size,
  child: MineSiteScreen(
    view: MineSiteView.from(
      state: state,
      content: content,
      siteId: MiningSiteId.landingBasin,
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
    impactSequence: 0,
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

void main() {
  setUpAll(() async {
    if (kIsWeb) return;
    final fontFile = File('assets/fonts/Orbitron-Variable.ttf');
    if (fontFile.existsSync()) {
      final loader = FontLoader('Orbitron');
      loader.addFont(fontFile.readAsBytes().then(ByteData.sublistView));
      await loader.load();
    }
  });

  for (final size in [const Size(430, 932), const Size(874, 402)]) {
    testWidgets(
      'Mine Site ${size.width.toInt()}x${size.height.toInt()} visual contract',
      (tester) async {
        final state = _operationalState();
        await _pumpSurface(
          tester,
          size: size,
          child: MineSiteScreen(
            view: MineSiteView.from(
              state: state,
              content: _content,
              siteId: MiningSiteId.landingBasin,
              selectedBayId: null,
              isBusy: false,
            ),
            fleetDock: FleetDockView.from(
              state: state,
              content: _content,
              selectedBayId: null,
              isBusy: false,
            ),
            cash: state.cash,
            reducedMotion: true,
            impactSequence: 0,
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

        await expectLater(
          find.byType(MineSiteScreen),
          matchesGoldenFile(
            'goldens/mine_site_${size.width.toInt()}x${size.height.toInt()}.png',
          ),
        );
      },
      // Golden stale after the spatial grid cutover (pannable MiningGridMap
      // plus Surveying lock badges); regenerate on Linux (FreeType).
      // Structural coverage lives in mine_site_screen_test.dart and
      // mining_grid_map_test.dart.
      skip: true,
    );
  }

  // HPA-1241 frames E/F/H use finite authored HP at the visible lodes; the
  // map geometry is the merged 8x22 field, not the mockup's pre-map layout.
  testWidgets('E: two working finite mines, HP and occupied slots', (
    tester,
  ) async {
    await _pumpMineSite(
      tester,
      size: const Size(874, 402),
      state: _finiteState(remainingHp: {7: 60, 8: 180}, cargo: 100),
      content: _finiteContent,
    );
    await expectLater(
      find.byType(MineSiteScreen),
      matchesGoldenFile('goldens/exhaustion_e_landscape_874x402.png'),
    );
  }, skip: kIsWeb || !Platform.isLinux);

  testWidgets('F: one dry idle mine beside a working mine', (tester) async {
    await _pumpMineSite(
      tester,
      size: const Size(430, 932),
      state: _finiteState(
        remainingHp: {7: 60, 8: 0},
        cargo: 50,
        refillAt: _now.add(const Duration(hours: 1, minutes: 5)),
      ),
      content: _finiteContent,
    );
    await expectLater(
      find.byType(MineSiteScreen),
      matchesGoldenFile('goldens/exhaustion_f_dry_idle_430x932.png'),
    );
  }, skip: kIsWeb || !Platform.isLinux);

  testWidgets('F narrow: dry idle mine at 360 dp', (tester) async {
    await _pumpMineSite(
      tester,
      size: const Size(360, 640),
      state: _finiteState(
        remainingHp: {7: 60, 8: 0},
        cargo: 50,
        refillAt: _now.add(const Duration(hours: 1, minutes: 5)),
      ),
      content: _finiteContent,
    );
    await expectLater(
      find.byType(MineSiteScreen),
      matchesGoldenFile('goldens/exhaustion_f_dry_idle_360x640.png'),
    );
  }, skip: kIsWeb || !Platform.isLinux);

  testWidgets('G: Site Deck dry/idle warning', (tester) async {
    final state = _finiteState(
      remainingHp: {7: 0, 8: 120},
      cargo: 40,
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
        onUnlockSite: (_) {},
        onSellCargo: () {},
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
      state: _finiteState(remainingHp: {7: null, 8: null}, cargo: 100),
      content: _finiteContent,
    );
    await expectLater(
      find.byType(MineSiteScreen),
      matchesGoldenFile('goldens/exhaustion_h_restored_430x932.png'),
    );
  }, skip: kIsWeb || !Platform.isLinux);

  testWidgets(
    'Stellar Map portrait visual contract',
    (tester) async {
      final state = MiningSave.initial(nowUtc: _now);
      await _pumpSurface(
        tester,
        size: const Size(430, 932),
        child: StellarMapScreen(
          view: StellarMapView.from(state: state, content: _content),
          content: _content,
          onUnlock: (_) {},
          onTravel: (_) {},
          onRelaunch: () {},
        ),
      );

      await expectLater(
        find.byType(StellarMapScreen),
        matchesGoldenFile('goldens/stellar_map_430x932.png'),
      );
    },
    // HPA-285: golden stale after 815d17c restructured non-active planet
    // cards into a single sequential Column; regenerate on Linux (FreeType).
    // Structural coverage lives in stellar_map_screen_test.dart.
    skip: true,
  );
}
