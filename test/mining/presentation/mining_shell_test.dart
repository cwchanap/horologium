import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' show BoxHeightStyle;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart'
    show
        PaintingContext,
        RenderAbsorbPointer,
        RenderAnimatedOpacity,
        RenderBox,
        RenderClipOval,
        RenderClipPath,
        RenderClipRect,
        RenderClipRRect,
        RenderClipRSuperellipse,
        RenderConstrainedBox,
        RenderCustomMultiChildLayoutBox,
        RenderCustomPaint,
        RenderDecoratedBox,
        RenderFractionalTranslation,
        RenderIgnorePointer,
        RenderObject,
        RenderOffstage,
        RenderPadding,
        RenderParagraph,
        RenderPhysicalModel,
        RenderPhysicalShape,
        RenderPointerListener,
        RenderPositionedBox,
        RenderProxyBox,
        RenderRepaintBoundary,
        RenderSemanticsAnnotations,
        RenderShaderMask,
        RenderStack;
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:horologium/game/audio_manager.dart';
import 'package:horologium/game/resources/resource_type.dart';
import 'package:horologium/game/storage_alerts.dart';
import 'package:horologium/mining/mining_content.dart';
import 'package:horologium/mining/mining_controller.dart';
import 'package:horologium/mining/mining_grid.dart';
import 'package:horologium/mining/mining_save_repository.dart';
import 'package:horologium/mining/mining_simulation.dart';
import 'package:horologium/mining/mining_state.dart';
import 'package:horologium/mining/star_map_view.dart';
import 'package:horologium/mining/world_map_layout.dart';
import 'package:horologium/mining/presentation/mining_grid_map.dart';
import 'package:horologium/mining/presentation/mining_hex.dart';
import 'package:horologium/mining/presentation/mining_hud.dart';
import 'package:horologium/mining/presentation/mining_sheet_frame.dart';
import 'package:horologium/mining/presentation/mining_navigation.dart';
import 'package:horologium/mining/presentation/mine_site_screen.dart';
import 'package:horologium/mining/presentation/mining_drag.dart';
import 'package:horologium/mining/presentation/mining_shell.dart';
import 'package:horologium/mining/presentation/mining_site_controls.dart';
import 'package:horologium/mining/presentation/mining_theme.dart';
import 'package:horologium/mining/presentation/mining_visuals.dart';
import 'package:horologium/mining/site_deck_view.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/fake_background_music_player.dart';
import '../../support/fake_storage_alert_platform.dart';
import '../../support/mining_grid_fixtures.dart';
import '../../support/mining_visual_frames.dart';
import 'mining_shell_harness.dart';

class FailingMiningSaveRepository extends MiningSaveRepository {
  var failSaves = false;

  @override
  Future<void> save(MiningSave state) async {
    if (failSaves) throw Exception('storage unavailable');
    await super.save(state);
  }
}

class FlakyLoadMiningSaveRepository extends MiningSaveRepository {
  var failLoads = true;
  var loadCount = 0;

  @override
  Future<MiningLoadResult> load({required DateTime nowUtc}) {
    loadCount++;
    if (failLoads) throw StateError('storage unavailable');
    return super.load(nowUtc: nowUtc);
  }
}

class DelayedMiningSaveRepository extends MiningSaveRepository {
  var saveStarted = Completer<void>();
  var allowSave = Completer<void>();
  var saveCount = 0;
  var delayNextSave = false;

  @override
  Future<void> save(MiningSave state) async {
    saveCount++;
    if (delayNextSave) {
      delayNextSave = false;
      saveStarted.complete();
      await allowSave.future;
    }
    await super.save(state);
  }
}

class DelayedAudioPrefsManager extends AudioManager {
  DelayedAudioPrefsManager({
    required super.backgroundMusicPlayer,
    super.soundEffectPlayer,
  });

  final loadStarted = Completer<void>();
  final allowLoad = Completer<void>();

  @override
  Future<void> loadPrefs() async {
    if (!loadStarted.isCompleted) loadStarted.complete();
    await allowLoad.future;
    await super.loadPrefs();
  }
}

/// Records every effect cue the shell requests, so reward tests never depend
/// on player timing. BGM is a no-op fake and needle drops never reach audio.
class RecordingAudioManager extends AudioManager {
  RecordingAudioManager()
    : super(backgroundMusicPlayer: FakeBackgroundMusicPlayer());

  final sounds = <GameSound>[];

  int count(GameSound sound) => sounds.where((cue) => cue == sound).length;

  @override
  Future<void> maybeStartBgm() async {}

  @override
  Future<void> playSound(GameSound sound) async => sounds.add(sound);
}

final _start = miningShellTestStart;

/// One authored site, for the shared open-Motherlode history helper.
final _historySite = MiningContentRegistry.stellarMining().site(
  MiningSiteId.landingBasin,
);

/// A legal Surveying-0 Landing Basin deploy cell.
final landingRigCell = firstPlayableCell(
  MiningContentRegistry.stellarMining().site(MiningSiteId.landingBasin),
);

/// Landing Basin's authored Motherlode deploy cell.
final _landingMotherlodeCell = motherlodeDeployCell(MiningSiteId.landingBasin);

/// A Landing Basin cell adjacent to a seam (half-weight capacity), so a move to
/// a pocket is legal at 899.75 cargo but blocked once it crosses 900.
final _landingSeamCell = () {
  final site = MiningContentRegistry.stellarMining().site(
    MiningSiteId.landingBasin,
  );
  final seams = {
    for (final deposit in site.deposits)
      if (deposit.size == 2) ...site.perimeterCellsByDeposit[deposit]!,
  };
  // The deepest seam cell clear of the right-hand depth rail keeps a pocket
  // row in one viewport with it.
  return deployableMiningCells(
    site,
    openBands: 2,
  ).lastWhere((cell) => seams.contains(cell) && cell.x <= 5);
}();

/// Authored deposit index mined from [landingRigCell].
final landingRigDepositIndex = () {
  final deposits = MiningContentRegistry.stellarMining()
      .site(MiningSiteId.landingBasin)
      .deposits;
  return deposits.indexOf(
    uniqueAdjacentDeposit(deposits: deposits, cell: landingRigCell)!,
  );
}();

MiningSave deployedLandingBasin(DateTime now) {
  final base = MiningSave.initial(nowUtc: now);
  final landing = base.sites[MiningSiteId.landingBasin]!;
  final sites = <MiningSiteId, SiteProgress>{...base.sites};
  sites[MiningSiteId.landingBasin] = landing.copyWith(
    commissioned: true,
    mines: openMotherlodeHistory(_historySite),
    rigPlacements: [MiningRigPlacement(tier: RigTier.t1, cell: landingRigCell)],
  );
  return base.copyWith(sites: sites);
}

/// Unlimited-pocket mechanics content for alert/accrual-window tests: one
/// pocket T1 keeps producing past the production pocket clear time.
final unlimitedMiningContent = MiningContentRegistry.stellarMining(
  maxMineHp: const {},
);

/// Uncommissioned Landing Basin staffed by one T1 on
/// [unlimitedMiningContent], with no history.
MiningSave unlimitedLandingState(DateTime now, {double cargo = 0}) {
  final base = MiningSave.initial(nowUtc: now);
  return base.copyWith(
    sites: {
      ...base.sites,
      MiningSiteId.landingBasin: base.sites[MiningSiteId.landingBasin]!
          .copyWith(
            stage: MiningSiteStage.built,
            storedAmount: cargo,
            rigPlacements: [
              MiningRigPlacement(tier: RigTier.t1, cell: landingRigCell),
            ],
          ),
    },
  );
}

MiningSave deployedLandingState(DateTime now, {double cargo = 0}) {
  final base = MiningSave.initial(nowUtc: now);
  final landing = base.sites[MiningSiteId.landingBasin]!;
  final sites = <MiningSiteId, SiteProgress>{...base.sites};
  sites[MiningSiteId.landingBasin] = landing.copyWith(
    commissioned: true,
    mines: openMotherlodeHistory(_historySite),
    storedAmount: cargo,
    rigPlacements: [MiningRigPlacement(tier: RigTier.t1, cell: landingRigCell)],
  );
  return base.copyWith(
    sites: sites,
    docks: {
      ...base.docks,
      MiningPlanetId.homeworld: {
        ...base.docks[MiningPlanetId.homeworld]!,
        DockBayId.b1: null,
      },
    },
  );
}

MiningSave mixedKeepSellStockpileState(DateTime now) {
  final base = deployedLandingState(now, cargo: 510);
  final sites = <MiningSiteId, SiteProgress>{...base.sites};
  for (final id in const [MiningSiteId.frozenBasin, MiningSiteId.ochreBasin]) {
    sites[id] = sites[id]!.copyWith(stage: MiningSiteStage.built);
  }
  return base.copyWith(
    unlockedPlanetIds: const {
      MiningPlanetId.homeworld,
      MiningPlanetId.lunarFrontier,
      MiningPlanetId.marsFrontier,
    },
    sites: sites,
    stock: {...base.stock, ResourceType.ironOre: 25000},
    keep: {...base.keep, ResourceType.gold: null},
  );
}

/// Landing Basin staffed by one T1 rig, uncommissioned, with the mine under
/// that rig dry until [refillIn] under the finite [content]. Only the actual
/// dry mine carries history, so partial finite fixtures stay decodable.
MiningSave dryRefillingLandingState(
  DateTime now, {
  required MiningContentRegistry content,
  required Duration refillIn,
  double cargo = 0,
}) {
  final base = MiningSave.initial(nowUtc: now);
  final landing = base.sites[MiningSiteId.landingBasin]!;
  final deposits = content.site(MiningSiteId.landingBasin).deposits;
  final target = uniqueAdjacentDeposit(
    deposits: deposits,
    cell: landingRigCell,
  )!;
  final mines = [...landing.mines];
  mines[deposits.indexOf(target)] = MineProgress(
    remainingHp: 0,
    refillAtUtc: now.add(refillIn),
    everExhausted: true,
  );
  return base.copyWith(
    sites: {
      ...base.sites,
      MiningSiteId.landingBasin: landing.copyWith(
        storedAmount: cargo,
        rigPlacements: [
          MiningRigPlacement(tier: RigTier.t1, cell: landingRigCell),
        ],
        mines: mines,
      ),
    },
  );
}

/// Landing Basin with the Motherlode open and one T1 rig idling on each deposit
/// of [dryDeposits] (indices into the authored list), the state a player is in
/// when the goal strip says to reach the Motherlode. A deposit's rig takes its
/// first perimeter cell unless [rigCells] names another.
MiningSave idleBelowMotherlodeState(
  DateTime now, {
  required List<int> dryDeposits,
  Map<int, MiningGridCell> rigCells = const {},
}) {
  final base = MiningSave.initial(nowUtc: now);
  final landing = base.sites[MiningSiteId.landingBasin]!;
  final site = MiningContentRegistry.stellarMining().site(
    MiningSiteId.landingBasin,
  );
  final mines = openMotherlodeHistory(_historySite);
  final rigs = <MiningRigPlacement>[];
  for (final index in dryDeposits) {
    final deposit = site.deposits[index];
    mines[index] = MineProgress(
      remainingHp: 0,
      refillAtUtc: now.add(const Duration(hours: 2)),
      everExhausted: true,
    );
    rigs.add(
      MiningRigPlacement(
        tier: RigTier.t1,
        cell:
            rigCells[index] ??
            deployableMiningCells(site, openBands: deposit.size).firstWhere(
              (cell) =>
                  uniqueAdjacentDeposit(deposits: site.deposits, cell: cell) ==
                  deposit,
            ),
      ),
    );
  }
  return base.copyWith(
    sites: {
      ...base.sites,
      MiningSiteId.landingBasin: landing.copyWith(
        stage: MiningSiteStage.built,
        mines: mines,
        rigPlacements: rigs,
      ),
    },
  );
}

Finder _inGoalStrip(Finder matching) => find.descendant(
  of: find.byKey(const Key('site-deck-next-goal')),
  matching: matching,
);

/// A free Surveying-0 perimeter cell of Landing Basin, distinct from
/// [landingRigCell], used to deploy a freshly spawned rig without re-tapping
/// the dock.
final _freeLandingDeployCell = deployableMiningCells(
  MiningContentRegistry.stellarMining().site(MiningSiteId.landingBasin),
).firstWhere((cell) => cell != landingRigCell);

/// A legal Surveying-3 Frozen Basin deploy cell.
final frozenRigCell = firstPlayableCell(
  MiningContentRegistry.stellarMining().site(MiningSiteId.frozenBasin),
);

/// Homeworld mastered, Lunar Frontier unlocked and active at Surveying 3,
/// with one T1 rig mining Frozen Basin from [frozenRigCell].
MiningSave deployedFrozenBasinState(
  DateTime now, {
  double cargo = 0,
  bool withRig = true,
}) {
  final base = homeworldMasteredState(now, surveying: 3);
  return base.copyWith(
    unlockedPlanetIds: {MiningPlanetId.homeworld, MiningPlanetId.lunarFrontier},
    activePlanetId: MiningPlanetId.lunarFrontier,
    sites: {
      ...base.sites,
      MiningSiteId.frozenBasin: base.sites[MiningSiteId.frozenBasin]!.copyWith(
        stage: MiningSiteStage.built,
        commissioned: true,
        mines: openMotherlodeHistory(_historySite),
        storedAmount: cargo,
        rigPlacements: [
          if (withRig)
            MiningRigPlacement(tier: RigTier.t1, cell: frozenRigCell),
        ],
      ),
    },
  );
}

/// Surveying-0 legal deploy cell for Carbon Ridge, used to prove dock
/// selection does not leak across sites.
final _carbonRidgeCell = deployableMiningCells(
  MiningContentRegistry.stellarMining().site(MiningSiteId.carbonRidge),
).first;

final _graniteCraterDeployCell = graniteCraterDeployCell;
final _osmiumDeployCell = osmiumDeployCell;

/// The authored right-edge bottom pocket: tapping this cell after scrolling
/// also proves the rightmost tap column stays reachable beside the rail.
const _workflowPocketCell = MiningGridCell(7, 21);

/// A shared-adjacency gap between pockets (0,20) and (2,20).
const _workflowAmbiguousCell = MiningGridCell(1, 20);

/// A second distinct pocket at (4,20), staffed before commissioning.
const _workflowSecondPocketCell = MiningGridCell(4, 21);

/// First perimeter cells of the first two seams, opened by two distinct
/// dried pockets.
const _workflowSeamCell = MiningGridCell(0, 14);
const _workflowSecondSeamCell = MiningGridCell(3, 14);

/// A unique perimeter cell below the left Surveying-1 lode at (0,9); the
/// twelve-column layout puts the right-side column x=3 between the first two
/// lodes, so it is no longer unique.
const _workflowLodeCell = MiningGridCell(1, 12);

/// Fresh Landing Basin with 400 seeded cash so the ordered workflow can spawn
/// one T1 and buy the 300-cash Surveying 1 research before any sale. A
/// pristine save starts at 100 cash.
MiningSave workflowStartState(DateTime now) =>
    MiningSave.initial(nowUtc: now).copyWith(cash: 400);

MiningSave deployedCarbonRidgeState(DateTime now) {
  final base = MiningSave.initial(nowUtc: now);
  return base.copyWith(
    sites: {
      ...base.sites,
      MiningSiteId.carbonRidge: base.sites[MiningSiteId.carbonRidge]!.copyWith(
        stage: MiningSiteStage.built,
        commissioned: true,
        mines: openMotherlodeHistory(_historySite),
        rigPlacements: [
          MiningRigPlacement(tier: RigTier.t1, cell: _carbonRidgeCell),
        ],
      ),
    },
  );
}

/// Two producers across unlocked planets with a clear earliest fill:
/// Landing Basin (Homeworld, full in 7200 s) and Frozen Basin (Lunar
/// Frontier, full in 6600 s from 600 stored units at 1.00/s).
MiningSave multiProducerState(DateTime now) {
  final base = homeworldMasteredState(now, surveying: 3);
  return base.copyWith(
    unlockedPlanetIds: {MiningPlanetId.homeworld, MiningPlanetId.lunarFrontier},
    sites: {
      ...base.sites,
      MiningSiteId.landingBasin: base.sites[MiningSiteId.landingBasin]!
          .copyWith(
            rigPlacements: [
              MiningRigPlacement(tier: RigTier.t1, cell: landingRigCell),
            ],
          ),
      MiningSiteId.frozenBasin: base.sites[MiningSiteId.frozenBasin]!.copyWith(
        stage: MiningSiteStage.built,
        commissioned: true,
        mines: openMotherlodeHistory(_historySite),
        storedAmount: 600,
        rigPlacements: [
          MiningRigPlacement(tier: RigTier.t1, cell: frozenRigCell),
        ],
      ),
    },
  );
}

Future<void> pumpMiningTick(
  WidgetTester tester,
  TestClock clock, {
  Duration elapsed = const Duration(seconds: 1),
}) async {
  clock.now = clock.now.add(elapsed);
  await tester.pump(const Duration(seconds: 1));
}

/// The key of the shell's non-blocking result feedback panel, attached to
/// the styled panel Container.
const Key miningResultPanelKey = Key('mining-result-panel');

Finder get _resultPanel => find.byKey(miningResultPanelKey);

const List<Size> _feedbackViewports = [
  Size(360, 640),
  Size(390, 844),
  Size(874, 402),
];

/// Asserts the visible result panel carries the authored dark style:
/// MiningTheme.panel background with a 12px accent border, an Orbitron 13px
/// primary-text message, and live-region semantics. Tests calling this must
/// have enabled semantics via [WidgetTester.ensureSemantics].
void expectThemedResultPanel(WidgetTester tester, Finder message) {
  expect(_resultPanel, findsOneWidget);
  expect(find.descendant(of: _resultPanel, matching: message), findsOneWidget);
  final decoration =
      tester.widget<Container>(_resultPanel).decoration! as BoxDecoration;
  expect(decoration.color, MiningTheme.panel);
  expect(decoration.borderRadius, BorderRadius.circular(12));
  expect((decoration.border! as Border).top.color, MiningTheme.accent);
  final text = tester.widget<Text>(
    find.descendant(of: _resultPanel, matching: message),
  );
  expect(text.style?.fontFamily, 'Orbitron');
  expect(text.style?.fontSize, 13);
  expect(text.style?.fontWeight, FontWeight.w600);
  expect(text.style?.fontFamilyFallback, const ['IBM Plex Mono']);
  expect(text.style?.color, MiningTheme.primaryText);
  expect(
    tester
        .getSemantics(message)
        .getSemanticsData()
        .flagsCollection
        .isLiveRegion,
    isTrue,
  );
}

/// Asserts the result panel renders fully opaque: any ancestor [Opacity] or
/// [FadeTransition] that could fade it must sit at 1.0, so an entrance fade
/// fails on the frame this helper is called in — geometry alone cannot
/// detect a fade.
void expectPanelFullyVisible(WidgetTester tester) {
  for (final element
      in find
          .ancestor(of: _resultPanel, matching: find.byType(Opacity))
          .evaluate()) {
    expect(
      element.widget as Opacity,
      isA<Opacity>().having((o) => o.opacity, 'opacity', 1.0),
      reason: 'result panel is faded by an ancestor Opacity',
    );
  }
  for (final element
      in find
          .ancestor(of: _resultPanel, matching: find.byType(FadeTransition))
          .evaluate()) {
    final opacity = element.widget as FadeTransition;
    expect(
      opacity.opacity.value,
      1.0,
      reason: 'result panel is mid-fade in an ancestor FadeTransition',
    );
  }
}

/// Asserts the visible result panel's rect does not intersect [chrome].
void expectPanelClearOf(WidgetTester tester, Finder chrome) {
  expect(chrome, findsOneWidget, reason: 'chrome $chrome must be present');
  final panel = tester.getRect(_resultPanel);
  final blocked = tester.getRect(chrome);
  final intersects =
      panel.left < blocked.right &&
      panel.right > blocked.left &&
      panel.top < blocked.bottom &&
      panel.bottom > blocked.top;
  expect(
    intersects,
    isFalse,
    reason: 'result panel $panel overlaps $chrome at $blocked',
  );
}

/// Taps the upper or lower quarter of a nav button so both portions of the
/// interactive hit region are exercised during visible feedback.
Future<void> tapNavPortion(
  WidgetTester tester,
  Finder navButton, {
  required bool upper,
}) async {
  final rect = tester.getRect(navButton);
  await tester.tapAt(
    Offset(rect.center.dx, rect.top + rect.height * (upper ? .25 : .75)),
  );
}

/// Asserts the surface or sheet for [destination] is showing.
void expectDestinationReached(
  WidgetTester tester,
  MiningNavigationDestination destination,
) {
  switch (destination) {
    case MiningNavigationDestination.siteDeck:
      expect(find.byKey(const Key('site-deck-scroll')), findsOneWidget);
      expect(find.byKey(const Key('mine-site-screen')), findsNothing);
    case MiningNavigationDestination.technology:
      expect(find.byKey(const Key('mining-technology-sheet')), findsOneWidget);
    case MiningNavigationDestination.stockpile:
      expect(find.byKey(const Key('mining-stockpile-sheet')), findsOneWidget);
    case MiningNavigationDestination.starMap:
      expect(find.byKey(const Key('star-map-screen')), findsOneWidget);
    case MiningNavigationDestination.settings:
      expect(find.byKey(const Key('mining-settings-sheet')), findsOneWidget);
  }
}

/// Enters Landing Basin and sells its cargo so a success message is visible
/// while the navigation is exercised. Pass `settle: Duration.zero` to keep
/// the caller on the panel's first rendered frame without advancing fake
/// time, so the four-second clock starts at show time.
Future<void> showSaleFeedback(
  WidgetTester tester, {
  Duration settle = const Duration(milliseconds: 300),
}) async {
  final enter = find.byKey(const Key('site-card-landingBasin-enter'));
  await tester.ensureVisible(enter);
  await tester.pump();
  await tester.tap(enter);
  await tester.pump();
  await tester.tap(find.byKey(const Key('mine-site-sell')));
  await tester.pump(settle);
  expect(find.textContaining('Sold'), findsOneWidget);
}

/// Enters Landing Basin and taps an empty dock bay so the rejection message
/// is visible while the navigation is exercised. Pass
/// `settle: Duration.zero` to keep the caller on the panel's first rendered
/// frame without advancing fake time, so the four-second clock starts at
/// show time.
Future<void> showRejectionFeedback(
  WidgetTester tester, {
  Duration settle = const Duration(milliseconds: 300),
}) async {
  final enter = find.byKey(const Key('site-card-landingBasin-enter'));
  await tester.ensureVisible(enter);
  await tester.pump();
  await tester.tap(enter);
  await tester.pump();
  // The keyed Container is clipped inside the bay's MiningHex, so tap the
  // InkWell ancestor that actually receives the gesture.
  final emptyBay = find.ancestor(
    of: find.byKey(const ValueKey<String>('b3')),
    matching: find.byType(InkWell),
  );
  await tester.tap(emptyBay);
  await tester.pump(settle);
  expect(find.text('Select an occupied rig bay.'), findsOneWidget);
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets(
    'open technology sheet adapts to rotation and preserves the visor',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(430, 932);
      final audio = AudioManager(
        backgroundMusicPlayer: FakeBackgroundMusicPlayer(),
        soundEffectPlayer: FakeBackgroundMusicPlayer(),
      );
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        await audio.dispose();
      });
      await tester.pumpWidget(
        MaterialApp(
          home: MiningShell(
            nowUtc: () => _start,
            audioManager: audio,
            storageAlerts: StorageAlerts(platform: FakeStorageAlertPlatform()),
          ),
        ),
      );
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      shellHandles(tester).openTechnology();
      await tester.pumpAndSettle();
      final sheet = find.byKey(const Key('mining-technology-sheet'));
      expect(tester.getRect(sheet).top, greaterThan(130));
      expect(tester.getSize(sheet).width, 430);
      tester.view.physicalSize = const Size(874, 402);
      await tester.pumpAndSettle();
      expect(
        tester.getRect(find.byKey(const Key('mining-sheet-panel'))).left,
        greaterThan(300),
      );
      expect(
        tester.getSize(find.byKey(const Key('mining-sheet-panel'))).width,
        528,
      );
      final scene = find.byType(MiningSheetScene);
      final navigation = tester.widget<MiningNavigationBar>(
        find.descendant(of: scene, matching: find.byType(MiningNavigationBar)),
      );
      expect(navigation.selected, MiningNavigationDestination.technology);
      expect(
        tester
            .widget<Image>(find.byKey(const Key('mining-sheet-background')))
            .image,
        AssetImage(
          MiningContentRegistry.stellarMining()
              .site(MiningSiteId.landingBasin)
              .cavernAsset,
        ),
      );
      expect(tester.takeException(), isNull);
      await tester.tap(
        find.descendant(
          of: scene,
          matching: find.byKey(const Key('mining-nav-settings')),
        ),
      );
      await tester.pumpAndSettle();
      expect(sheet, findsNothing);
      expect(find.byKey(const Key('mining-settings-sheet')), findsOneWidget);
      await tester.tap(find.bySemanticsLabel('Close Settings'));
      await tester.pumpAndSettle();
      expect(sheet, findsNothing);
    },
  );

  testWidgets(
    'technology sheet HUD refreshes cargo while the foreground timer accrues',
    (tester) async {
      final repository = CountingMiningSaveRepository();
      await repository.save(deployedLandingState(_start));
      final clock = TestClock(_start);
      await pumpShell(tester, repository: repository, clock: clock);

      shellHandles(tester).openTechnology();
      await tester.pump();

      MiningCargoGauge sheetGauge() => tester.widget<MiningCargoGauge>(
        find.descendant(
          of: find.byType(MiningSheetScene),
          matching: find.byKey(const Key('mining-cargo-gauge')),
        ),
      );

      expect(sheetGauge().cargo, 0);

      await pumpMiningTick(tester, clock);
      await tester.pump();

      expect(sheetGauge().cargo, greaterThan(0));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('the sheet cargo gauge values only the active planet', (
    tester,
  ) async {
    final content = MiningContentRegistry.stellarMining();
    final base = deployedLandingState(_start, cargo: 100);
    final repository = CountingMiningSaveRepository();
    await repository.save(
      base.copyWith(
        technology: const TechnologyLevels(surveying: 3),
        unlockedPlanetIds: {
          MiningPlanetId.homeworld,
          MiningPlanetId.lunarFrontier,
        },
        sites: {
          ...base.sites,
          MiningSiteId.frozenBasin: base.sites[MiningSiteId.frozenBasin]!
              .copyWith(
                stage: MiningSiteStage.built,
                commissioned: true,
                mines: openMotherlodeHistory(_historySite),
                storedAmount: 600,
                rigPlacements: [
                  MiningRigPlacement(tier: RigTier.t1, cell: frozenRigCell),
                ],
              ),
        },
      ),
    );
    await pumpShell(tester, repository: repository);

    shellHandles(tester).openTechnology();
    await tester.pump();

    // The Lunar cargo must survive loading for the active-planet
    // assertions to detect a gauge that sums across planets: an
    // uncommissioned or rigless site would clamp to zero on decode.
    expect(
      shellHandles(
        tester,
      ).controller.state.sites[MiningSiteId.frozenBasin]!.storedAmount,
      600,
    );

    final gauge = tester.widget<MiningCargoGauge>(
      find.descendant(
        of: find.byType(MiningSheetScene),
        matching: find.byKey(const Key('mining-cargo-gauge')),
      ),
    );
    expect(gauge.cargo, 100);
    expect(
      gauge.projectedValue,
      base.saleValue(content, MiningPlanetId.homeworld),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('renders the Site Deck and active-planet HUD', (tester) async {
    await pumpShell(tester);

    expect(find.byKey(const Key('site-deck-scroll')), findsOneWidget);
    expect(
      find.byKey(const Key('fleet-dock')),
      findsNothing,
      reason: 'Fleet management is Mine-Site-only.',
    );
    expect(find.byKey(const Key('mining-bottom-navigation')), findsOneWidget);
    expect(find.byKey(const Key('mining-cash-chip')), findsOneWidget);
    expect(find.byKey(const Key('mining-cargo-gauge')), findsOneWidget);
    expect(find.text('HOMEWORLD'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const Key('mining-cash-chip')),
        matching: find.text('100'),
      ),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('bottom navigation opens the full-screen Star map locally', (
    tester,
  ) async {
    await pumpShell(tester);

    await tester.tap(find.byKey(const Key('mining-nav-starMap')));
    await tester.pump();

    expect(find.byKey(const Key('star-map-screen')), findsOneWidget);
    expect(find.byKey(const Key('site-deck-scroll')), findsNothing);

    await tester.tap(find.byKey(const Key('mining-nav-siteDeck')));
    await tester.pump();
    expect(find.byKey(const Key('site-deck-scroll')), findsOneWidget);
  });

  testWidgets('navigation shows five destinations in mockup order', (
    tester,
  ) async {
    await pumpShell(tester);

    expect(MiningNavigationDestination.values, [
      MiningNavigationDestination.siteDeck,
      MiningNavigationDestination.technology,
      MiningNavigationDestination.stockpile,
      MiningNavigationDestination.starMap,
      MiningNavigationDestination.settings,
    ]);
    var previousRight = double.negativeInfinity;
    for (final destination in MiningNavigationDestination.values) {
      final control = find.byKey(Key('mining-nav-${destination.name}'));
      expect(control, findsOneWidget);
      final rect = tester.getRect(control);
      expect(rect.left, greaterThanOrEqualTo(previousRight));
      previousRight = rect.right;
    }
    expect(
      find.descendant(
        of: find.byKey(const Key('mining-nav-stockpile')),
        matching: find.byIcon(Icons.inventory_2_outlined),
      ),
      findsOneWidget,
    );
    expect(
      find.byWidgetPredicate(
        (widget) => widget is MiningHex && widget.semanticLabel == 'Stockpile',
      ),
      findsOneWidget,
    );
  });

  testWidgets(
    'Stockpile navigation sets a keep and sells, persisting stock and cash',
    (tester) async {
      final repository = CountingMiningSaveRepository();
      await repository.save(deployedLandingState(_start, cargo: 510));
      await pumpShell(tester, repository: repository);

      await tester.tap(find.byKey(const Key('mining-nav-stockpile')));
      await pumpSheet(tester);
      final sheet = find.byKey(const Key('mining-stockpile-sheet'));
      expect(sheet, findsOneWidget);
      expect(find.byKey(const Key('stockpile-row-gold')), findsOneWidget);

      await tester.tap(find.byKey(const Key('stockpile-row-gold')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('stockpile-keep-500-gold')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      var state = shellHandles(tester).controller.state;
      expect(state.keep[ResourceType.gold], 500);
      expect(sheet, findsOneWidget);

      await tester.tap(find.byKey(const Key('stockpile-sell')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      state = shellHandles(tester).controller.state;
      expect(state.stock[ResourceType.gold], 500);
      expect(state.cash, 140);
      expect(state.sites[MiningSiteId.landingBasin]!.storedAmount, 0);
      expect(
        tester.widget<Text>(find.byKey(const Key('stockpile-held-gold'))).data,
        '500',
      );

      final persisted = await repository.load(nowUtc: _start);
      expect(persisted.state.keep[ResourceType.gold], 500);
      expect(persisted.state.stock[ResourceType.gold], 500);
      expect(persisted.state.cash, 140);
      expect(persisted.state.sites[MiningSiteId.landingBasin]!.storedAmount, 0);

      await tester.tap(find.bySemanticsLabel('Close Stockpile'));
      await pumpSheet(tester);
      expect(sheet, findsNothing);
      expect(find.text('Sold 40 cash.'), findsOneWidget);
    },
  );

  testWidgets(
    '640x360 landscape keeps every navigation destination clear and tappable '
    'with Stockpile open',
    (tester) async {
      final repository = CountingMiningSaveRepository();
      await repository.save(deployedLandingState(_start, cargo: 510));
      await pumpShell(
        tester,
        repository: repository,
        viewport: const Size(640, 360),
        useViewSafeArea: true,
      );

      await tester.tap(find.byKey(const Key('mining-nav-stockpile')));
      await pumpSheet(tester);
      final sheet = find.byKey(const Key('mining-stockpile-sheet'));
      expect(sheet, findsOneWidget);

      final scene = find.byType(MiningSheetScene);
      final navigation = tester.widget<MiningNavigationBar>(
        find.descendant(of: scene, matching: find.byType(MiningNavigationBar)),
      );
      expect(navigation.selected, MiningNavigationDestination.stockpile);
      final panel = tester.getRect(find.byKey(const Key('mining-sheet-panel')));
      for (final destination in MiningNavigationDestination.values) {
        final control = find.descendant(
          of: scene,
          matching: find.byKey(Key('mining-nav-${destination.name}')),
        );
        expect(control, findsOneWidget, reason: destination.name);
        expect(
          control.hitTestable(),
          findsOneWidget,
          reason: '${destination.name} must stay tappable beside the panel',
        );
        expect(
          tester.getRect(control).overlaps(panel),
          isFalse,
          reason: '${destination.name} must stay visible beside the panel',
        );
      }
      expect(
        find.byKey(const Key('stockpile-sell')).hitTestable(),
        findsOneWidget,
      );

      await tester.tap(
        find.descendant(
          of: scene,
          matching: find.byKey(const Key('mining-nav-settings')),
        ),
      );
      await tester.pumpAndSettle();
      expect(sheet, findsNothing);
      expect(find.byKey(const Key('mining-settings-sheet')), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    '640x360 landscape reserves horizontal safe-area insets beside the '
    'Stockpile panel',
    (tester) async {
      final repository = CountingMiningSaveRepository();
      await repository.save(mixedKeepSellStockpileState(_start));
      await pumpShell(
        tester,
        repository: repository,
        viewport: const Size(640, 360),
        safeArea: const EdgeInsets.only(left: 44, right: 44),
        textScale: 1.3,
        useViewSafeArea: true,
      );

      await tester.tap(find.byKey(const Key('mining-nav-stockpile')));
      await pumpSheet(tester);
      expect(find.byKey(const Key('mining-stockpile-sheet')), findsOneWidget);

      final sell = find.byKey(const Key('stockpile-sell'));
      expect(
        find.descendant(of: sell, matching: find.text('+800,000')),
        findsOneWidget,
      );
      final tile = find.byKey(const Key('stockpile-kept-gold'));
      expect(tile, findsOneWidget);
      final strip = find.descendant(
        of: find.byKey(const Key('stockpile-sell-card')),
        matching: find.byType(SingleChildScrollView),
      );
      expect(strip, findsOneWidget);
      final tileRect = tester.getRect(tile);
      final stripRect = tester.getRect(strip);
      expect(stripRect.contains(tileRect.topLeft), isTrue);
      expect(
        stripRect.contains(tileRect.bottomRight - const Offset(1, 1)),
        isTrue,
      );
      await tester.tap(tile);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('Gold +510'), findsOneWidget);

      final scene = find.byType(MiningSheetScene);
      final navigation = find.descendant(
        of: scene,
        matching: find.byKey(const Key('mining-bottom-navigation')),
      );
      final panel = tester.getRect(find.byKey(const Key('mining-sheet-panel')));
      final navigationRect = tester.getRect(navigation);
      expect(panel.left, closeTo(navigationRect.right + 8, .5));
      for (final destination in MiningNavigationDestination.values) {
        final control = find.descendant(
          of: scene,
          matching: find.byKey(Key('mining-nav-${destination.name}')),
        );
        expect(control.hitTestable(), findsOneWidget, reason: destination.name);
        expect(
          tester.getRect(control).overlaps(panel),
          isFalse,
          reason: destination.name,
        );
      }
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('a failed Sell from Stockpile pops the sheet and reports', (
    tester,
  ) async {
    final repository = DelayedMiningSaveRepository();
    await repository.save(deployedLandingState(_start, cargo: 10));
    await pumpShell(tester, repository: repository);
    shellHandles(tester).openStockpile();
    await pumpSheet(tester);
    final sheet = find.byKey(const Key('mining-stockpile-sheet'));
    expect(sheet, findsOneWidget);

    repository.delayNextSave = true;
    await tester.tap(find.byKey(const Key('stockpile-sell')));
    await repository.saveStarted.future;
    await tester.pump();
    expect(
      tester.widget<InkWell>(find.byKey(const Key('stockpile-sell'))).onTap,
      isNull,
    );
    expect(
      find.ancestor(
        of: find.byKey(const Key('stockpile-sell')),
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is Semantics &&
              widget.properties.label == 'Finishing previous action…',
        ),
      ),
      findsOneWidget,
    );

    repository.allowSave.completeError(StateError('save failed'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(sheet, findsNothing);
    expect(find.text('Sale failed.'), findsOneWidget);
    final state = shellHandles(tester).controller.state;
    expect(state.cash, 100);
    expect(state.sites[MiningSiteId.landingBasin]!.storedAmount, 10);
  });

  testWidgets('a failed keep edit from Stockpile pops the sheet and reports', (
    tester,
  ) async {
    final repository = DelayedMiningSaveRepository();
    await repository.save(deployedLandingState(_start, cargo: 10));
    await pumpShell(tester, repository: repository);
    shellHandles(tester).openStockpile();
    await pumpSheet(tester);
    final sheet = find.byKey(const Key('mining-stockpile-sheet'));
    expect(sheet, findsOneWidget);
    await tester.tap(find.byKey(const Key('stockpile-row-gold')));
    await tester.pump();

    repository.delayNextSave = true;
    await tester.tap(find.byKey(const Key('stockpile-keep-500-gold')));
    await repository.saveStarted.future;
    await tester.pump();
    expect(
      tester
          .widget<InkWell>(find.byKey(const Key('stockpile-keep-500-gold')))
          .onTap,
      isNull,
    );

    repository.allowSave.completeError(StateError('save failed'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(sheet, findsNothing);
    expect(find.text('Action failed.'), findsOneWidget);
    expect(shellHandles(tester).controller.state.keep[ResourceType.gold], 0);
  });

  testWidgets('Star map unlock and travel settle through serialized actions', (
    tester,
  ) async {
    final initial = MiningSave.initial(nowUtc: _start);
    final sites = <MiningSiteId, SiteProgress>{...initial.sites};
    for (final site
        in MiningContentRegistry.stellarMining()
            .planet(MiningPlanetId.homeworld)
            .sites) {
      sites[site.id] = sites[site.id]!.copyWith(
        stage: MiningSiteStage.built,
        commissioned: true,
        mines: openMotherlodeHistory(_historySite),
      );
    }
    final repository = CountingMiningSaveRepository();
    await repository.save(
      initial.copyWith(
        cash: 203_000,
        technology: const TechnologyLevels(surveying: 3),
        surveyedPlanetIds: const {MiningPlanetId.lunarFrontier},
        sites: sites,
      ),
    );
    await pumpShell(tester, repository: repository);

    await tester.tap(find.byKey(const Key('mining-nav-starMap')));
    await tester.pump();
    final unlock = find.byKey(
      const Key('mining-star-map-unlock-lunarFrontier'),
    );
    await tester.ensureVisible(unlock);
    await tester.tap(unlock);
    await tester.pump(const Duration(milliseconds: 300));

    final controller = shellHandles(tester).controller;
    expect(controller.state.activePlanetId, MiningPlanetId.lunarFrontier);
    expect(
      controller.state.unlockedPlanetIds,
      contains(MiningPlanetId.lunarFrontier),
    );

    final travel = find.byKey(const Key('mining-star-map-travel-homeworld'));
    await tester.tap(find.byKey(const Key('star-map-node-homeworld')));
    await tester.pump();
    await tester.ensureVisible(travel);
    await tester.tap(travel);
    await tester.pump(const Duration(milliseconds: 300));
    expect(controller.state.activePlanetId, MiningPlanetId.homeworld);
    expect(repository.saveCount, greaterThanOrEqualTo(3));
  });

  testWidgets('survey then unlock run through the visible Star map buttons', (
    tester,
  ) async {
    final repository = CountingMiningSaveRepository();
    await repository.save(
      homeworldMasteredState(_start, surveying: 3, cash: 200000),
    );
    final audio = RecordingAudioManager();
    addTearDown(audio.dispose);
    await pumpShell(tester, repository: repository, audioManager: audio);

    await tester.tap(find.byKey(const Key('mining-nav-starMap')));
    await tester.pump();
    expect(
      tester.widget<Text>(find.byKey(const Key('star-map-sheet-title'))).data,
      'Lunar Frontier',
    );
    final survey = find.byKey(
      const Key('mining-star-map-survey-lunarFrontier'),
    );
    expect(survey, findsOneWidget);
    await tester.tap(survey);
    await tester.pump(const Duration(milliseconds: 300));

    final controller = shellHandles(tester).controller;
    expect(controller.state.cash, 190000);
    expect(controller.state.surveyedPlanetIds, {MiningPlanetId.lunarFrontier});
    expect(controller.state.unlockedPlanetIds, {MiningPlanetId.homeworld});
    expect(find.text('Lunar Frontier surveyed.'), findsOneWidget);
    expect(audio.count(GameSound.upgrade), 1);
    expect(audio.count(GameSound.milestone), 0);
    final afterSurvey = await repository.load(nowUtc: _start);
    expect(afterSurvey.state.surveyedPlanetIds, {MiningPlanetId.lunarFrontier});
    expect(afterSurvey.state.cash, 190000);

    final unlock = find.byKey(
      const Key('mining-star-map-unlock-lunarFrontier'),
    );
    expect(unlock, findsOneWidget);
    await tester.tap(unlock);
    await tester.pump(const Duration(milliseconds: 300));
    expect(controller.state.cash, 0);
    expect(controller.state.unlockedPlanetIds, {
      MiningPlanetId.homeworld,
      MiningPlanetId.lunarFrontier,
    });
    expect(controller.state.surveyedPlanetIds, isEmpty);
    expect(controller.state.activePlanetId, MiningPlanetId.lunarFrontier);
    expect(find.text('Lunar Frontier unlocked.'), findsOneWidget);
    expect(audio.count(GameSound.upgrade), 1);
    expect(audio.count(GameSound.milestone), 1);
    final afterUnlock = await repository.load(nowUtc: _start);
    expect(afterUnlock.state.unlockedPlanetIds, {
      MiningPlanetId.homeworld,
      MiningPlanetId.lunarFrontier,
    });
    expect(afterUnlock.state.surveyedPlanetIds, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'relaunch cancels cleanly and confirms through the one mutation path',
    (tester) async {
      final clock = TestClock(_start);
      final repository = DelayedMiningSaveRepository();
      await repository.save(finalPlanetMasteredState(clock.now));
      final effects = FakeBackgroundMusicPlayer();
      final audio = AudioManager(
        backgroundMusicPlayer: FakeBackgroundMusicPlayer(),
        soundEffectPlayer: effects,
      );
      addTearDown(audio.dispose);
      await pumpShell(
        tester,
        repository: repository,
        clock: clock,
        audioManager: audio,
      );

      await tester.tap(find.byKey(const Key('mining-nav-starMap')));
      await tester.pump();
      final action = find.byKey(const Key('star-map-relaunch-action'));
      await tester.ensureVisible(action);
      await tester.pump();
      await tester.tap(action);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('mining-relaunch-sheet')), findsOneWidget);

      // Cancel just dismisses; nothing mutates or navigates.
      await tester.ensureVisible(find.byKey(const Key('relaunch-cancel')));
      await tester.tap(find.byKey(const Key('relaunch-cancel')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('mining-relaunch-sheet')), findsNothing);
      expect(find.byKey(const Key('star-map-screen')), findsOneWidget);
      var state = shellHandles(tester).controller.state;
      expect(state.cash, 1_000_000);
      expect(state.relaunchCount, 0);
      expect(state.activePlanetId, MiningPlanetId.values.last);
      expect(
        effects.playedAssets,
        everyElement('audio/tap.wav'),
        reason: 'cancelling plays no action sound',
      );

      // Confirm: dismiss, one save in flight, no celebration yet.
      await tester.tap(action);
      await tester.pumpAndSettle();
      final savesBefore = repository.saveCount;
      repository.delayNextSave = true;
      await tester.ensureVisible(find.byKey(const Key('relaunch-confirm')));
      await tester.tap(find.byKey(const Key('relaunch-confirm')));
      await repository.saveStarted.future;
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('mining-relaunch-sheet')), findsNothing);
      expect(repository.saveCount, savesBefore + 1);
      expect(find.byKey(const Key('star-map-screen')), findsOneWidget);
      expect(
        effects.playedAssets.where((path) => path == 'audio/milestone.wav'),
        isEmpty,
        reason: 'milestone waits for successful persistence',
      );

      repository.allowSave.complete();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(
        effects.playedAssets.where((path) => path == 'audio/milestone.wav'),
        hasLength(1),
      );
      expect(find.byKey(const Key('site-deck-scroll')), findsOneWidget);
      state = shellHandles(tester).controller.state;
      expect(state.cash, 100);
      expect(state.relaunchCount, 1);
      expect(state.activePlanetId, MiningPlanetId.homeworld);
      expect(state.unlockedPlanetIds, {MiningPlanetId.homeworld});

      final reloaded = await repository.load(nowUtc: clock.now);
      expect(reloaded.state.relaunchCount, 1);
      expect(reloaded.state.cash, 100);
    },
  );

  testWidgets(
    'relaunch confirm during a queued save reports busy, not silence',
    (tester) async {
      final clock = TestClock(_start);
      final repository = DelayedMiningSaveRepository();
      await repository.save(finalPlanetMasteredState(clock.now));
      final effects = FakeBackgroundMusicPlayer();
      final audio = AudioManager(
        backgroundMusicPlayer: FakeBackgroundMusicPlayer(),
        soundEffectPlayer: effects,
      );
      addTearDown(audio.dispose);
      await pumpShell(
        tester,
        repository: repository,
        clock: clock,
        audioManager: audio,
      );

      await tester.tap(find.byKey(const Key('mining-nav-starMap')));
      await tester.pump();
      final action = find.byKey(const Key('star-map-relaunch-action'));
      await tester.ensureVisible(action);
      await tester.pump();
      await tester.tap(action);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('mining-relaunch-sheet')), findsOneWidget);

      // A queued lifecycle-style checkpoint keeps the controller busy
      // while the sheet is open; the confirm used to die silently there.
      repository.delayNextSave = true;
      final checkpoint = shellHandles(tester).controller.checkpoint();
      await repository.saveStarted.future;
      await tester.pump();

      await tester.ensureVisible(find.byKey(const Key('relaunch-confirm')));
      await tester.tap(find.byKey(const Key('relaunch-confirm')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('mining-relaunch-sheet')), findsNothing);
      // The panel carries the busy message; the star-map planet cards
      // legitimately render their own busy labels once the shell rebuild
      // refreshes them with the queued save's busy state.
      expect(
        find.descendant(
          of: _resultPanel,
          matching: find.text('Finishing previous action…'),
        ),
        findsOneWidget,
      );
      expect(
        effects.playedAssets.where((path) => path == 'audio/reject.wav'),
        hasLength(1),
      );
      expect(
        effects.playedAssets.where((path) => path == 'audio/milestone.wav'),
        isEmpty,
      );

      repository.allowSave.complete();
      await checkpoint;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      final state = shellHandles(tester).controller.state;
      expect(state.relaunchCount, 0);
      expect(state.activePlanetId, MiningPlanetId.values.last);
    },
  );

  testWidgets(
    'travel clears the selected dock bay before the new planet view',
    (tester) async {
      final initial = MiningSave.initial(nowUtc: _start);
      final repository = CountingMiningSaveRepository();
      final sites = <MiningSiteId, SiteProgress>{...initial.sites};
      sites[MiningSiteId.frozenBasin] = sites[MiningSiteId.frozenBasin]!
          .copyWith(stage: MiningSiteStage.built);
      final lunarDock = <DockBayId, RigTier?>{
        ...initial.docks[MiningPlanetId.lunarFrontier]!,
        DockBayId.b1: RigTier.t1,
      };
      await repository.save(
        initial.copyWith(
          cash: 205_000,
          technology: const TechnologyLevels(surveying: 3),
          unlockedPlanetIds: {
            MiningPlanetId.homeworld,
            MiningPlanetId.lunarFrontier,
          },
          docks: {...initial.docks, MiningPlanetId.lunarFrontier: lunarDock},
          sites: sites,
        ),
      );
      await pumpShell(tester, repository: repository);

      await tester.tap(find.byKey(const Key('site-card-landingBasin-enter')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey<String>('b1')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('mining-nav-starMap')));
      await tester.pump();
      final travel = find.byKey(
        const Key('mining-star-map-travel-lunarFrontier'),
      );
      await tester.ensureVisible(travel);
      await tester.tap(travel);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.byKey(const Key('mining-nav-siteDeck')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('site-card-frozenBasin-enter')));
      await tester.pump();
      await tapGridCell(tester, frozenRigCell);
      await tester.pump(const Duration(milliseconds: 300));

      final state = shellHandles(tester).controller.state;
      expect(state.activePlanetId, MiningPlanetId.lunarFrontier);
      expect(state.sites[MiningSiteId.frozenBasin]!.rigPlacements, isEmpty);
    },
  );

  testWidgets('planet unlock clears the selected dock bay before activation', (
    tester,
  ) async {
    final initial = MiningSave.initial(nowUtc: _start);
    final repository = CountingMiningSaveRepository();
    final sites = <MiningSiteId, SiteProgress>{...initial.sites};
    for (final site
        in MiningContentRegistry.stellarMining()
            .planet(MiningPlanetId.homeworld)
            .sites) {
      sites[site.id] = sites[site.id]!.copyWith(
        stage: MiningSiteStage.built,
        commissioned: true,
        mines: openMotherlodeHistory(_historySite),
      );
    }
    await repository.save(
      initial.copyWith(
        cash: 205_000,
        technology: const TechnologyLevels(surveying: 3),
        surveyedPlanetIds: const {MiningPlanetId.lunarFrontier},
        sites: sites,
      ),
    );
    await pumpShell(tester, repository: repository);

    await tester.tap(find.byKey(const Key('site-card-landingBasin-enter')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey<String>('b1')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('mining-nav-starMap')));
    await tester.pump();
    final unlock = find.byKey(
      const Key('mining-star-map-unlock-lunarFrontier'),
    );
    await tester.ensureVisible(unlock);
    await tester.tap(unlock);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.byKey(const Key('mining-nav-siteDeck')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('site-card-frozenBasin-enter')));
    await tester.pump();
    await tapGridCell(tester, frozenRigCell);
    await tester.pump(const Duration(milliseconds: 300));

    final state = shellHandles(tester).controller.state;
    expect(state.activePlanetId, MiningPlanetId.lunarFrontier);
    expect(state.sites[MiningSiteId.frozenBasin]!.rigPlacements, isEmpty);
  });

  testWidgets('missing save attempts initial persistence', (tester) async {
    final repository = CountingMiningSaveRepository();

    await pumpShell(tester, repository: repository);

    expect(repository.saveCount, 1);
    expect(shellHandles(tester).controller.state.cash, 100);
  });

  testWidgets(
    'first Motherlode arrival celebrates; repeat deployment uses the rig cue',
    (tester) async {
      final repository = CountingMiningSaveRepository();
      final initial = MiningSave.initial(nowUtc: _start);
      await repository.save(
        initial.copyWith(
          sites: {
            ...initial.sites,
            MiningSiteId.landingBasin: initial.sites[MiningSiteId.landingBasin]!
                .copyWith(
                  stage: MiningSiteStage.built,
                  mines: openMotherlodeHistory(_historySite),
                ),
          },
        ),
      );
      final effects = FakeBackgroundMusicPlayer();
      final audio = AudioManager(
        backgroundMusicPlayer: FakeBackgroundMusicPlayer(),
        soundEffectPlayer: effects,
      );
      addTearDown(audio.dispose);
      await pumpShell(tester, repository: repository, audioManager: audio);
      expect(effects.playedAssets, ['audio/tap.wav']);
      await tester.tap(find.byKey(const Key('site-card-landingBasin-enter')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey<String>('b1')));
      await tester.pump();
      await tapGridCell(tester, _landingMotherlodeCell);
      await tester.pump(const Duration(milliseconds: 300));
      expect(effects.playedAssets.last, 'audio/milestone.wav');
      expect(
        shellHandles(
          tester,
        ).controller.state.sites[MiningSiteId.landingBasin]!.commissioned,
        isTrue,
      );
      expect(
        find.text('Landing Basin commissioned. Motherlode never runs dry.'),
        findsOneWidget,
      );
      expect(find.text('Rig deployed.'), findsNothing);

      await tapGridCell(tester, _landingMotherlodeCell);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.byKey(const ValueKey<String>('b1')));
      await tester.pump();
      await tapGridCell(tester, _landingMotherlodeCell);
      await tester.pump(const Duration(milliseconds: 300));
      expect(effects.playedAssets.last, 'audio/rig.wav');
      // A later deploy to the commissioned site is the plain message again.
      expect(find.text('Rig deployed.'), findsOneWidget);
      expect(find.textContaining('commissioned'), findsNothing);
      expect(
        effects.playedAssets.where((path) => path == 'audio/milestone.wav'),
        hasLength(1),
      );
    },
  );

  for (final size in _feedbackViewports) {
    testWidgets(
      'the commissioned message is gold and clear of Back and the rail at '
      '${size.width.toInt()}x${size.height.toInt()}',
      (tester) async {
        final repository = CountingMiningSaveRepository();
        final initial = MiningSave.initial(nowUtc: _start);
        await repository.save(
          initial.copyWith(
            sites: {
              ...initial.sites,
              MiningSiteId.landingBasin: initial
                  .sites[MiningSiteId.landingBasin]!
                  .copyWith(
                    stage: MiningSiteStage.built,
                    mines: openMotherlodeHistory(_historySite),
                  ),
            },
          ),
        );
        await pumpShell(
          tester,
          repository: repository,
          viewport: size,
          useViewSafeArea: true,
        );
        await tester.tap(find.byKey(const Key('site-card-landingBasin-enter')));
        await tester.pump();
        await tester.tap(find.byKey(const ValueKey<String>('b1')));
        await tester.pump();
        await tapGridCell(tester, _landingMotherlodeCell);
        await tester.pump(const Duration(milliseconds: 300));

        const message =
            'Landing Basin commissioned. Motherlode never runs dry.';
        final text = find.descendant(
          of: _resultPanel,
          matching: find.text(message),
        );
        expect(text, findsOneWidget);
        final decoration =
            tester.widget<Container>(_resultPanel).decoration! as BoxDecoration;
        expect((decoration.border! as Border).top.color, MiningTheme.warning);
        expect(tester.widget<Text>(text).style?.color, MiningTheme.warning);
        final panel = tester.getRect(_resultPanel);
        expect(panel.left, greaterThanOrEqualTo(0));
        expect(panel.top, greaterThanOrEqualTo(0));
        expect(panel.right, lessThanOrEqualTo(size.width));
        expect(panel.bottom, lessThanOrEqualTo(size.height));
        // Landscape has no Back button; its first band heading is covered by
        // the batch-1 placement tests.
        if (size.width < size.height) {
          expectPanelClearOf(tester, find.byKey(const Key('mine-site-back')));
        }
        expectPanelClearOf(tester, find.byKey(const Key('mining-depth-rail')));
        // Pass-through like every other result message.
        expect(
          tester
              .widget<IgnorePointer>(
                find
                    .ancestor(
                      of: _resultPanel,
                      matching: find.byType(IgnorePointer),
                    )
                    .first,
              )
              .ignoring,
          isTrue,
        );
      },
    );
  }

  // The rig that just reached the Motherlode must not hide behind the gold
  // message, wherever the player had scrolled the cell to.
  group('the commissioned message keeps the placed rig visible', () {
    const message = 'Landing Basin commissioned. Motherlode never runs dry.';
    const configs = [
      (size: Size(360, 640), padding: EdgeInsets.zero),
      (size: Size(390, 844), padding: EdgeInsets.only(top: 47, bottom: 34)),
      (size: Size(412, 915), padding: EdgeInsets.zero),
      (size: Size(874, 402), padding: EdgeInsets.only(left: 47, right: 47)),
    ];
    // The Motherlode's lowest placement row, where a rig dragged up from below
    // lands, and a cell on its right edge beside the Sell column.
    const cells = [MiningGridCell(4, 6), MiningGridCell(8, 5)];

    Future<void> openWithMotherlode(
      WidgetTester tester, {
      required bool byMove,
      required Size size,
      required EdgeInsets padding,
    }) async {
      final repository = CountingMiningSaveRepository();
      if (byMove) {
        final base = deployedLandingState(_start);
        await repository.save(
          base.copyWith(
            sites: {
              ...base.sites,
              MiningSiteId.landingBasin: base.sites[MiningSiteId.landingBasin]!
                  .copyWith(commissioned: false),
            },
          ),
        );
      } else {
        final initial = MiningSave.initial(nowUtc: _start);
        await repository.save(
          initial.copyWith(
            sites: {
              ...initial.sites,
              MiningSiteId.landingBasin: initial
                  .sites[MiningSiteId.landingBasin]!
                  .copyWith(
                    stage: MiningSiteStage.built,
                    mines: openMotherlodeHistory(_historySite),
                  ),
            },
          ),
        );
      }
      await pumpShell(
        tester,
        repository: repository,
        viewport: size,
        safeArea: padding,
        useViewSafeArea: true,
      );
      await _enterLanding(tester);
      if (!byMove) await _selectBay(tester, DockBayId.b1);
    }

    void expectPanelClearOfCellAndChrome(
      WidgetTester tester,
      MiningGridCell cell,
    ) {
      expect(
        find.descendant(of: _resultPanel, matching: find.text(message)),
        findsOneWidget,
      );
      final panel = tester.getRect(_resultPanel);
      final placed = gridCellRect(tester, cell);
      expect(
        panel.overlaps(placed),
        isFalse,
        reason: 'panel $panel hides the placed rig at $placed',
      );
      final size = tester.view.physicalSize;
      expect(panel.left, greaterThanOrEqualTo(0));
      expect(panel.top, greaterThanOrEqualTo(0));
      expect(panel.right, lessThanOrEqualTo(size.width));
      expect(panel.bottom, lessThanOrEqualTo(size.height));
      // Every earlier guarantee stays: Back, the HUD, the rail and the Sell
      // and dock chrome are never covered.
      for (final key in const [
        'mine-site-back',
        'mining-cash-chip',
        'mine-site-cargo',
        'mining-depth-rail',
        'fleet-dock',
        'mining-bottom-navigation',
        'mine-site-toolbar',
        'mine-site-right-rail',
      ]) {
        if (tester.any(find.byKey(Key(key)))) {
          expectPanelClearOf(tester, find.byKey(Key(key)));
        }
      }
      expectPanelClearOf(
        tester,
        find
            .ancestor(
              of: find.byKey(const Key('mine-site-sell')),
              matching: find.byType(Column),
            )
            .first,
      );
      // Pass-through like every other result message.
      expect(
        tester
            .widget<IgnorePointer>(
              find
                  .ancestor(
                    of: _resultPanel,
                    matching: find.byType(IgnorePointer),
                  )
                  .first,
            )
            .ignoring,
        isTrue,
      );
    }

    /// No band heading the map shows is covered by the panel.
    void expectBandHeadingsClear(WidgetTester tester) {
      final screen = Offset.zero & tester.view.physicalSize;
      var headings = 0;
      for (final band in MiningBand.values) {
        final label = find.byKey(Key('mining-band-label-${band.name}'));
        if (tester.getRect(label).overlaps(screen)) {
          headings++;
          expectPanelClearOf(tester, label);
        }
      }
      expect(headings, greaterThan(0), reason: 'a heading must be on screen');
    }

    ScrollPosition gridScrollPosition(WidgetTester tester) => tester
        .state<ScrollableState>(
          find
              .descendant(
                of: find.byKey(const Key('mining-grid-map')),
                matching: find.byType(Scrollable),
              )
              .first,
        )
        .position;

    /// Scrolls the map so [cell]'s top edge sits at [top] on screen.
    Future<void> scrollGridCellTopTo(
      WidgetTester tester,
      MiningGridCell cell,
      double top,
    ) async {
      final frame = find.byKey(const Key('mining-grid-initial-frame-opacity'));
      for (var i = 0; i < 2; i++) {
        if (tester.widget<Opacity>(frame).opacity == 1) break;
        await tester.pump();
      }
      final position = gridScrollPosition(tester);
      position.jumpTo(position.pixels + gridCellRect(tester, cell).top - top);
      await tester.pump();
      expect(gridCellRect(tester, cell).top, closeTo(top, 1));
    }

    Future<void> placeRig(
      WidgetTester tester,
      MiningGridCell cell, {
      required bool byMove,
    }) async {
      if (byMove) {
        final source = _dragPlacedSource(tester, landingRigCell);
        await _dragBegin(tester, source);
        await _dragDropCell(tester, source, cell);
      } else {
        await tester.tapAt(gridCellRect(tester, cell).center);
        await tester.pump(const Duration(milliseconds: 300));
      }
    }

    for (final cell in cells) {
      for (final config in configs) {
        for (final (anchor, where) in const [
          (0.0, 'at the top'),
          (.5, 'mid-way'),
          (1.0, 'at the bottom'),
        ]) {
          for (final byMove in const [false, true]) {
            testWidgets('after a ${byMove ? 'move' : 'deploy'} onto $cell with '
                'the cell $where at ${config.size} ${config.padding}', (
              tester,
            ) async {
              await openWithMotherlode(
                tester,
                byMove: byMove,
                size: config.size,
                padding: config.padding,
              );
              await scrollGridCellInBand(tester, cell, anchor);
              if (byMove) {
                final source = _dragPlacedSource(tester, landingRigCell);
                await _dragBegin(tester, source);
                await _dragDropCell(tester, source, cell);
              } else {
                await tester.tapAt(gridCellRect(tester, cell).center);
                await tester.pump(const Duration(milliseconds: 300));
              }

              expect(
                shellHandles(tester)
                    .controller
                    .state
                    .sites[MiningSiteId.landingBasin]!
                    .commissioned,
                isTrue,
              );
              expectPanelClearOfCellAndChrome(tester, cell);
            });
          }
        }
      }
    }

    // A roomy landscape window keeps the message in its centred run above the
    // Sell column instead of stepping right of it, so the dodge also has to
    // work where the panel is not height-capped. The cell sits just below the
    // header, where the panel's resting place would cover it.
    testWidgets('after a deploy in a landscape window that does not step the '
        'message aside', (tester) async {
      await openWithMotherlode(
        tester,
        byMove: false,
        size: const Size(1280, 720),
        padding: EdgeInsets.zero,
      );
      const cell = MiningGridCell(4, 6);
      await scrollGridCellInBand(tester, cell, .15);
      await tester.tapAt(gridCellRect(tester, cell).center);
      await tester.pump(const Duration(milliseconds: 300));

      expectPanelClearOfCellAndChrome(tester, cell);
    });

    // The Motherlode's lowest placement row sits right above the Lodes heading
    // row, so the run just under the rig's cell begins on that heading. The
    // message steps past it: no visible band heading is covered, and the rig
    // stays visible.
    for (final (config, byMove) in [(configs[1], true), (configs[3], false)]) {
      testWidgets('after a ${byMove ? 'move' : 'deploy'} onto the lowest '
          'Motherlode row the message leaves the band headings readable at '
          '${config.size} ${config.padding}', (tester) async {
        await openWithMotherlode(
          tester,
          byMove: byMove,
          size: config.size,
          padding: config.padding,
        );
        const cell = MiningGridCell(4, 6);
        await scrollGridCellInBand(tester, cell, 0);
        if (byMove) {
          final source = _dragPlacedSource(tester, landingRigCell);
          await _dragBegin(tester, source);
          await _dragDropCell(tester, source, cell);
        } else {
          await tester.tapAt(gridCellRect(tester, cell).center);
          await tester.pump(const Duration(milliseconds: 300));
        }

        expectPanelClearOfCellAndChrome(tester, cell);
        expectBandHeadingsClear(tester);
      });
    }

    // The search used to run for a heading under the resting panel even when
    // the cell was far from it, and its runs were not bounded by the region:
    // a cell below the region pulled the panel down onto the Sell column, a
    // cell above it pulled the panel up onto Back, the cash chip and the cargo
    // gauge. The panel stays inside its region and clear of all of them. The
    // shorter twelve-column scene pins every cell above its viewport's dock,
    // so these are the lowest reachable stops for each viewport: the 360x640
    // pair sits the cell at its scroll floor, and the 390x844 pair parks the
    // cell below the cash chip (its bottom is 147 with the safe-area top),
    // where a tap still reaches it.
    for (final (config, cell, top, byMove) in [
      (configs[0], const MiningGridCell(3, 3), 224.0, false),
      (configs[0], const MiningGridCell(4, 6), 314.0, false),
      (configs[1], const MiningGridCell(3, 3), 151.0, false),
      (configs[1], const MiningGridCell(3, 3), 151.0, true),
    ]) {
      testWidgets('after a ${byMove ? 'move' : 'deploy'} onto $cell with its '
          'top at $top the message stays clear of the chrome and headings at '
          '${config.size} ${config.padding}', (tester) async {
        await openWithMotherlode(
          tester,
          byMove: byMove,
          size: config.size,
          padding: config.padding,
        );
        await scrollGridCellTopTo(tester, cell, top);
        await placeRig(tester, cell, byMove: byMove);

        expectPanelClearOfCellAndChrome(tester, cell);
        expectBandHeadingsClear(tester);
      });
    }

    // The cell is measured once when the message shows; the headings are too,
    // so a player scrolling while it is up does not make the one-second
    // refresh move it.
    for (final (config, byMove) in [(configs[1], true), (configs[3], false)]) {
      testWidgets('scrolling the map while the message shows does not move it '
          'after a ${byMove ? 'move' : 'deploy'} at ${config.size} '
          '${config.padding}', (tester) async {
        await openWithMotherlode(
          tester,
          byMove: byMove,
          size: config.size,
          padding: config.padding,
        );
        const cell = MiningGridCell(4, 6);
        await scrollGridCellInBand(tester, cell, 0);
        await placeRig(tester, cell, byMove: byMove);
        expectPanelClearOfCellAndChrome(tester, cell);
        final shown = tester.getRect(_resultPanel);

        final position = gridScrollPosition(tester);
        final before = position.pixels;
        position.jumpTo(
          before + 30 <= position.maxScrollExtent ? before + 30 : before - 30,
        );
        await tester.pump();
        expect(position.pixels, isNot(before), reason: 'the map must scroll');
        // The shell's one-second foreground refresh rebuilds the panel.
        await tester.pump(const Duration(milliseconds: 1100));
        expect(find.text(message), findsOneWidget);
        expect(tester.getRect(_resultPanel), shown);
      });
    }

    // The dodge belongs to the Mine Site that showed the cell: leaving it,
    // by Back or by the landscape toolbar, drops the cell, so the message rests
    // where any Site Deck message does.
    for (final config in configs) {
      final landscape = config.size.width > config.size.height;
      testWidgets('leaving the site puts it back at the Site Deck resting '
          'place at ${config.size} ${config.padding}', (tester) async {
        Future<void> leaveSite() async {
          await tester.tap(
            find.byKey(
              landscape
                  ? const Key('mining-nav-siteDeck')
                  : const Key('mine-site-back'),
            ),
          );
          await tester.pump();
          expect(find.byKey(const Key('site-deck-scroll')), findsOneWidget);
        }

        await openWithMotherlode(
          tester,
          byMove: false,
          size: config.size,
          padding: config.padding,
        );
        const cell = MiningGridCell(4, 6);
        await scrollGridCellInBand(tester, cell, 0);
        await tester.tapAt(gridCellRect(tester, cell).center);
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.text(message), findsOneWidget);

        await leaveSite();
        expect(find.text(message), findsOneWidget);
        final carried = tester.getRect(_resultPanel).top;

        // A message that never dodged a cell rests at the same place.
        await tester.pump(const Duration(seconds: 5));
        await showRejectionFeedback(tester, settle: Duration.zero);
        await leaveSite();
        expect(tester.getRect(_resultPanel).top, carried);
      });
    }

    // Only the commissioning message dodges the cell: a newer message replaces
    // it and rests where the same message does without any commissioning.
    for (final config in configs.where(
      (config) => config.size.width < config.size.height,
    )) {
      testWidgets('a newer message replaces the dodge and rests in its usual '
          'place at ${config.size} ${config.padding}', (tester) async {
        Future<void> tapEmptyBay() async {
          await tester.tap(
            find.ancestor(
              of: find.byKey(const ValueKey<String>('b3')),
              matching: find.byType(InkWell),
            ),
          );
          await tester.pump(const Duration(milliseconds: 300));
          expect(find.text('Select an occupied rig bay.'), findsOneWidget);
        }

        await openWithMotherlode(
          tester,
          byMove: false,
          size: config.size,
          padding: config.padding,
        );
        const cell = MiningGridCell(4, 6);
        await scrollGridCellInBand(tester, cell, 0);
        await tapEmptyBay();
        final resting = tester.getRect(_resultPanel).topLeft;
        await tester.pump(const Duration(seconds: 5));

        await _selectBay(tester, DockBayId.b1);
        await tester.tapAt(gridCellRect(tester, cell).center);
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.text(message), findsOneWidget);
        expect(
          tester.getRect(_resultPanel).topLeft,
          isNot(resting),
          reason: 'the commissioning message moves off the placed rig',
        );

        await tapEmptyBay();
        expect(find.text(message), findsNothing);
        expect(tester.getRect(_resultPanel).topLeft, resting);
      });
    }
  });

  testWidgets('a first Motherlode arrival by move shows the commissioned '
      'message with the milestone cue', (tester) async {
    final handle = tester.ensureSemantics();
    final base = deployedLandingState(_start);
    final repository = CountingMiningSaveRepository();
    await repository.save(
      base.copyWith(
        sites: {
          ...base.sites,
          MiningSiteId.landingBasin: base.sites[MiningSiteId.landingBasin]!
              .copyWith(commissioned: false),
        },
      ),
    );
    final audio = RecordingAudioManager();
    addTearDown(audio.dispose);
    await pumpShell(tester, repository: repository, audioManager: audio);
    await _enterLanding(tester);
    final source = landingRigCell;
    await _revealGridCell(tester, source);
    final motherlode = _dragMineSite(tester)
        .view
        .firstMoveCellByDeposit[source]!
        .keys
        .firstWhere(
          (deposit) => bandForDeposit(deposit) == MiningBand.motherlode,
        );
    final node = tester.getSemantics(
      find.byKey(Key('mining-rig-action-${source.x}-${source.y}')),
    );
    node.owner!.performAction(
      node.id,
      SemanticsAction.customAction,
      CustomSemanticsAction.getIdentifier(
        CustomSemanticsAction(label: _moveActionLabel(motherlode)),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));

    final state = shellHandles(tester).controller.state;
    expect(state.sites[MiningSiteId.landingBasin]!.commissioned, isTrue);
    expect(
      find.text('Landing Basin commissioned. Motherlode never runs dry.'),
      findsOneWidget,
    );
    expect(find.text('Rig moved.'), findsNothing);
    expect(audio.count(GameSound.milestone), 1);
    handle.dispose();
  });

  testWidgets('failed persistence rejects the action without success audio', (
    tester,
  ) async {
    final repository = DelayedMiningSaveRepository();
    final effects = FakeBackgroundMusicPlayer();
    final audio = AudioManager(
      backgroundMusicPlayer: FakeBackgroundMusicPlayer(),
      soundEffectPlayer: effects,
    );
    addTearDown(audio.dispose);
    await pumpShell(tester, repository: repository, audioManager: audio);
    await tester.tap(find.byKey(const Key('site-card-landingBasin-enter')));
    await tester.pump();
    repository.delayNextSave = true;
    await tester.tap(find.byKey(const Key('fleet-dock-spawn')));
    await tester.pump();
    repository.allowSave.completeError(StateError('save failed'));
    await tester.pump();
    expect(effects.playedAssets, [
      'audio/tap.wav',
      'audio/tap.wav',
      'audio/reject.wav',
    ]);
    expect(shellHandles(tester).controller.state.cash, 100);

    // The failed spawn leaves no phantom selected bay behind.
    await tapGridCell(tester, landingRigCell);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Select a rig from the dock.'), findsOneWidget);
    expect(
      shellHandles(
        tester,
      ).controller.state.sites[MiningSiteId.landingBasin]!.rigPlacements,
      isEmpty,
    );
  });

  testWidgets(
    'technology selection and dismissal use taps; muted entry is silent',
    (tester) async {
      SharedPreferences.setMockInitialValues({'audio.soundEnabled': false});
      final effects = FakeBackgroundMusicPlayer();
      final audio = AudioManager(
        backgroundMusicPlayer: FakeBackgroundMusicPlayer(),
        soundEffectPlayer: effects,
      );
      addTearDown(audio.dispose);
      await pumpShell(tester, audioManager: audio);
      expect(effects.playedAssets, isEmpty);
      await audio.setSoundEnabled(true);
      shellHandles(tester).openTechnology();
      await tester.pumpAndSettle();
      expect(effects.playedAssets, hasLength(1), reason: 'open');
      await tester.tap(find.byKey(const Key('technology-track-logistics')));
      await tester.pump();
      expect(effects.playedAssets, hasLength(2), reason: 'selection');
      await tester.tap(find.byKey(const Key('technology-track-logistics')));
      await tester.pump();
      await tester.tap(find.bySemanticsLabel('Close Technology'));
      await tester.pumpAndSettle();
      expect(effects.playedAssets, [
        'audio/tap.wav',
        'audio/tap.wav',
        'audio/tap.wav',
      ]);
    },
  );

  testWidgets('Mine Site wires bay selection, merge, spawn, and site exit', (
    tester,
  ) async {
    final repository = CountingMiningSaveRepository();
    await repository.save(MiningSave.initial(nowUtc: _start));
    final effects = FakeBackgroundMusicPlayer();
    final audio = AudioManager(
      backgroundMusicPlayer: FakeBackgroundMusicPlayer(),
      soundEffectPlayer: effects,
    );
    addTearDown(audio.dispose);
    await pumpShell(tester, repository: repository, audioManager: audio);

    await tester.tap(find.byKey(const Key('site-card-landingBasin-enter')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey<String>('b1')));
    await tester.tap(find.byKey(const ValueKey<String>('b2')));
    await tester.pump(const Duration(milliseconds: 300));

    final controller = shellHandles(tester).controller;
    expect(
      controller.state.docks[MiningPlanetId.homeworld]![DockBayId.b1],
      isNull,
    );
    expect(
      controller.state.docks[MiningPlanetId.homeworld]![DockBayId.b2],
      RigTier.t2,
    );
    expect(find.text('Rigs merged.'), findsOneWidget);

    await tester.tap(find.byKey(const Key('fleet-dock-spawn')));
    await tester.pump(const Duration(milliseconds: 300));
    expect(
      controller.state.docks[MiningPlanetId.homeworld]![DockBayId.b1],
      RigTier.t1,
    );
    expect(controller.state.cash, 75);

    await tester.tap(find.byKey(const Key('mine-site-back')));
    await tester.pump();
    expect(find.byKey(const Key('site-deck-scroll')), findsOneWidget);
    expect(
      find.byKey(const Key('fleet-dock')),
      findsNothing,
      reason: 'Fleet management is Mine-Site-only.',
    );
    expect(effects.playedAssets, [
      'audio/tap.wav',
      'audio/tap.wav',
      'audio/tap.wav',
      'audio/merge.wav',
      'audio/rig.wav',
      'audio/tap.wav',
    ]);
  });

  testWidgets('spawn selects its filled bay so the new rig deploys directly', (
    tester,
  ) async {
    final repository = CountingMiningSaveRepository();
    await repository.save(deployedLandingState(_start));
    await pumpShell(tester, repository: repository);

    await tester.tap(find.byKey(const Key('site-card-landingBasin-enter')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('fleet-dock-spawn')));
    await tester.binding.idle();
    await tester.pump(const Duration(milliseconds: 300));

    final state = shellHandles(tester).controller.state;
    expect(state.docks[MiningPlanetId.homeworld]![DockBayId.b1], RigTier.t1);

    // The new bay is not tapped again; the spawned T1 deploys straight away.
    await tapGridCell(tester, _freeLandingDeployCell);
    await tester.pump(const Duration(milliseconds: 300));

    final deployed = shellHandles(tester).controller.state;
    expect(deployed.docks[MiningPlanetId.homeworld]![DockBayId.b1], isNull);
    expect(
      deployed.sites[MiningSiteId.landingBasin]!.rigPlacements,
      contains(
        MiningRigPlacement(tier: RigTier.t1, cell: _freeLandingDeployCell),
      ),
    );
    expect(find.text('Rig deployed.'), findsOneWidget);
    expect(find.byKey(const Key('planet-mastery-card')), findsNothing);
  });

  testWidgets('a noncurrent T5 flips adaptive Spawn to T2 at 50', (
    tester,
  ) async {
    final repository = CountingMiningSaveRepository();
    // The noncurrent T5 sits on another active-planet site (not the Landing
    // Basin this test opens): Carbon Ridge is unlocked with an open
    // Motherlode band, so the placement survives save validation and the
    // offer flip must scan the whole planet, not the open site.
    final base = deployedLandingState(_start);
    await repository.save(
      base.copyWith(
        sites: {
          ...base.sites,
          MiningSiteId.carbonRidge: base.sites[MiningSiteId.carbonRidge]!
              .copyWith(
                stage: MiningSiteStage.built,
                commissioned: true,
                mines: openMotherlodeHistory(_historySite),
                rigPlacements: [
                  MiningRigPlacement(
                    tier: RigTier.t5,
                    cell: motherlodeDeployCell(MiningSiteId.carbonRidge),
                  ),
                ],
              ),
        },
        // B2 holds a T2: if spawn-selection protection broke, tapping it
        // could merge with the spawned T2.
        docks: {
          ...base.docks,
          MiningPlanetId.homeworld: {
            ...base.docks[MiningPlanetId.homeworld]!,
            DockBayId.b2: RigTier.t2,
          },
        },
      ),
    );
    final audio = RecordingAudioManager();
    addTearDown(audio.dispose);
    final semantics = tester.ensureSemantics();
    await pumpShell(tester, repository: repository, audioManager: audio);

    await tester.tap(find.byKey(const Key('site-card-landingBasin-enter')));
    await tester.pump();

    // The placed T5 (neither selected nor docked) offers T2 at 50. The hex
    // merges its cost text into the label, so match the hint as a pattern.
    expect(
      find.bySemanticsLabel(RegExp('Spawn a T2 rig for 50 cash')),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const Key('fleet-dock-spawn')));
    await tester.binding.idle();
    await tester.pump(const Duration(milliseconds: 300));

    var state = shellHandles(tester).controller.state;
    expect(state.cash, 50);
    // First free bay: deployedLandingState emptied b1 (its rig's origin
    // bay); b2 holds the fixture's same-tier T2.
    expect(state.docks[MiningPlanetId.homeworld]![DockBayId.b1], RigTier.t2);
    expect(find.text('T2 rig spawned.'), findsOneWidget);
    expect(audio.count(GameSound.rig), 1);

    // Spawn selected the filled bay itself, so what follows exercises real
    // selection state rather than an absent selection.
    expect(
      find.bySemanticsLabel('Dock bay B1: Selected T2 rig.'),
      findsOneWidget,
    );
    // The spawned selection offers no tap merge, not even against the
    // same-tier T2 in B2: tapping B2 selects it instead of merging.
    expect(
      find.bySemanticsLabel('Dock bay B2: Merge with selected bay.'),
      findsNothing,
    );
    final saves = repository.saveCount;
    await tester.tap(find.byKey(const ValueKey<String>('b2')));
    await tester.pump(const Duration(milliseconds: 300));
    expect(
      find.bySemanticsLabel('Dock bay B2: Selected T2 rig.'),
      findsOneWidget,
    );
    expect(find.text('Rigs merged.'), findsNothing);
    expect(repository.saveCount, saves);
    expect(
      shellHandles(tester).controller.state.docks[MiningPlanetId.homeworld]!,
      {
        DockBayId.b1: RigTier.t2,
        DockBayId.b2: RigTier.t2,
        DockBayId.b3: null,
        DockBayId.b4: null,
      },
    );

    // A second adaptive Spawn (the remaining 50 cash affords it) fills B3
    // and selects it. The spawn selection again offers no tap merge, not
    // even against the same-tier T2 in B1.
    await tester.tap(find.byKey(const Key('fleet-dock-spawn')));
    await tester.binding.idle();
    await tester.pump(const Duration(milliseconds: 300));

    state = shellHandles(tester).controller.state;
    expect(state.cash, 0);
    expect(state.docks[MiningPlanetId.homeworld]![DockBayId.b3], RigTier.t2);
    expect(
      find.bySemanticsLabel('Dock bay B3: Selected T2 rig.'),
      findsOneWidget,
    );
    expect(
      find.bySemanticsLabel('Dock bay B1: Merge with selected bay.'),
      findsNothing,
    );

    // The very next cell tap deploys the spawned B3 T2 directly, with no
    // dock tap in between; B1 and B2 stay docked.
    await tapGridCell(tester, _freeLandingDeployCell);
    await tester.pump(const Duration(milliseconds: 300));

    state = shellHandles(tester).controller.state;
    expect(state.docks[MiningPlanetId.homeworld]![DockBayId.b1], RigTier.t2);
    expect(state.docks[MiningPlanetId.homeworld]![DockBayId.b2], RigTier.t2);
    expect(state.docks[MiningPlanetId.homeworld]![DockBayId.b3], isNull);
    expect(
      state.sites[MiningSiteId.landingBasin]!.rigPlacements,
      contains(
        MiningRigPlacement(tier: RigTier.t2, cell: _freeLandingDeployCell),
      ),
    );
    semantics.dispose();
  });

  /// A T2 in B2 with B1, B3 and B4 free: two spawns put a T1 in B1, then B3
  /// (selected), the UAT repro for the accidental tap merge.
  Future<void> pumpTwoSpawnedT1s(WidgetTester tester) async {
    final base = MiningSave.initial(nowUtc: _start);
    final repository = CountingMiningSaveRepository();
    await repository.save(
      base.copyWith(
        docks: {
          ...base.docks,
          MiningPlanetId.homeworld: {
            DockBayId.b1: null,
            DockBayId.b2: RigTier.t2,
            DockBayId.b3: null,
            DockBayId.b4: null,
          },
        },
      ),
    );
    await pumpShell(tester, repository: repository);
    await tester.tap(find.byKey(const Key('site-card-landingBasin-enter')));
    await tester.pump();
    for (var i = 0; i < 2; i++) {
      await tester.tap(find.byKey(const Key('fleet-dock-spawn')));
      await tester.binding.idle();
      await tester.pump(const Duration(milliseconds: 300));
    }
    final dock = shellHandles(
      tester,
    ).controller.state.docks[MiningPlanetId.homeworld]!;
    expect(dock[DockBayId.b1], RigTier.t1);
    expect(dock[DockBayId.b3], RigTier.t1);
  }

  Map<DockBayId, RigTier?> homeworldDock(WidgetTester tester) =>
      shellHandles(tester).controller.state.docks[MiningPlanetId.homeworld]!;

  for (final size in const [Size(360, 640), Size(390, 844), Size(874, 402)]) {
    testWidgets(
      'tapping another dock rig after a spawn selects it without merging at '
      '${size.width.toInt()}x${size.height.toInt()}',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final base = MiningSave.initial(nowUtc: _start);
        final repository = CountingMiningSaveRepository();
        await repository.save(
          base.copyWith(
            docks: {
              ...base.docks,
              MiningPlanetId.homeworld: {
                DockBayId.b1: null,
                DockBayId.b2: RigTier.t2,
                DockBayId.b3: null,
                DockBayId.b4: null,
              },
            },
          ),
        );
        await pumpShell(tester, repository: repository, viewport: size);
        if (size.width > size.height) {
          await tester.dragUntilVisible(
            find.byKey(const Key('site-card-landingBasin-enter')),
            find.byKey(const Key('site-deck-scroll')),
            const Offset(0, -200),
          );
        }
        await tester.tap(find.byKey(const Key('site-card-landingBasin-enter')));
        await tester.pump();
        for (var i = 0; i < 2; i++) {
          await tester.tap(find.byKey(const Key('fleet-dock-spawn')));
          await tester.binding.idle();
          await tester.pump(const Duration(milliseconds: 300));
        }
        expect(
          find.bySemanticsLabel('Dock bay B3: Selected T1 rig.'),
          findsOneWidget,
        );
        // The spawned selection offers no tap merge, in copy or semantics.
        expect(
          find.bySemanticsLabel('Dock bay B1: Merge with selected bay.'),
          findsNothing,
        );
        final saves = repository.saveCount;

        await tester.tap(find.byKey(const ValueKey<String>('b1')));
        await tester.pump(const Duration(milliseconds: 300));

        expect(homeworldDock(tester), {
          DockBayId.b1: RigTier.t1,
          DockBayId.b2: RigTier.t2,
          DockBayId.b3: RigTier.t1,
          DockBayId.b4: null,
        });
        expect(repository.saveCount, saves);
        expect(find.text('Rigs merged.'), findsNothing);
        expect(
          find.bySemanticsLabel('Dock bay B1: Selected T1 rig.'),
          findsOneWidget,
        );
        expect(
          find.bySemanticsLabel('Dock bay B3: Selected T1 rig.'),
          findsNothing,
        );

        // The picked rig deploys on the next cell tap.
        await tapGridCell(tester, _freeLandingDeployCell);
        await tester.pump(const Duration(milliseconds: 300));
        final state = shellHandles(tester).controller.state;
        expect(homeworldDock(tester)[DockBayId.b1], isNull);
        expect(homeworldDock(tester)[DockBayId.b3], RigTier.t1);
        expect(
          state.sites[MiningSiteId.landingBasin]!.rigPlacements,
          contains(
            MiningRigPlacement(tier: RigTier.t1, cell: _freeLandingDeployCell),
          ),
        );
        semantics.dispose();
      },
    );
  }

  testWidgets('a rig the player picked by tap still merges with a tap', (
    tester,
  ) async {
    await pumpTwoSpawnedT1s(tester);

    // B1 is selected by the player after the spawn selection moved on, so the
    // next tap on the matching B3 merges exactly as before.
    await tester.tap(find.byKey(const ValueKey<String>('b1')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey<String>('b3')));
    await tester.binding.idle();
    await tester.pump(const Duration(milliseconds: 300));

    expect(homeworldDock(tester), {
      DockBayId.b1: null,
      DockBayId.b2: RigTier.t2,
      DockBayId.b3: RigTier.t2,
      DockBayId.b4: null,
    });
    expect(find.text('Rigs merged.'), findsOneWidget);
  });

  testWidgets('a spawned rig still merges when dragged onto another rig', (
    tester,
  ) async {
    await pumpTwoSpawnedT1s(tester);

    final gesture = await tester.startGesture(
      tester.getCenter(find.byKey(const ValueKey<String>('b3'))),
    );
    await tester.pump(const Duration(milliseconds: 100));
    await gesture.moveTo(
      tester.getCenter(find.byKey(const ValueKey<String>('b1'))),
    );
    await tester.pump(const Duration(milliseconds: 100));
    await gesture.up();
    await tester.binding.idle();
    await tester.pump(const Duration(milliseconds: 300));

    expect(homeworldDock(tester)[DockBayId.b3], isNull);
    expect(homeworldDock(tester)[DockBayId.b1], RigTier.t2);
    expect(find.text('Rigs merged.'), findsOneWidget);
  });

  testWidgets('merge keeps the combined rig selected so it deploys directly', (
    tester,
  ) async {
    final repository = CountingMiningSaveRepository();
    await repository.save(MiningSave.initial(nowUtc: _start));
    await pumpShell(tester, repository: repository);

    await tester.tap(find.byKey(const Key('site-card-landingBasin-enter')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey<String>('b1')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey<String>('b2')));
    await tester.binding.idle();
    await tester.pump(const Duration(milliseconds: 300));

    var state = shellHandles(tester).controller.state;
    expect(state.docks[MiningPlanetId.homeworld]![DockBayId.b1], isNull);
    expect(state.docks[MiningPlanetId.homeworld]![DockBayId.b2], RigTier.t2);
    expect(find.text('Rigs merged.'), findsOneWidget);

    // The target bay is not tapped again; the merged T2 deploys straight away.
    await tapGridCell(tester, landingRigCell);
    await tester.pump(const Duration(milliseconds: 300));

    state = shellHandles(tester).controller.state;
    expect(state.sites[MiningSiteId.landingBasin]!.rigPlacements, [
      MiningRigPlacement(tier: RigTier.t2, cell: landingRigCell),
    ]);
    expect(state.docks[MiningPlanetId.homeworld]![DockBayId.b2], isNull);
    expect(find.text('Rig deployed.'), findsOneWidget);
  });

  testWidgets('a failed merge keeps the source rig selected', (tester) async {
    final repository = DelayedMiningSaveRepository();
    await repository.save(MiningSave.initial(nowUtc: _start));
    final effects = FakeBackgroundMusicPlayer();
    final audio = AudioManager(
      backgroundMusicPlayer: FakeBackgroundMusicPlayer(),
      soundEffectPlayer: effects,
    );
    addTearDown(audio.dispose);
    await pumpShell(tester, repository: repository, audioManager: audio);

    await tester.tap(find.byKey(const Key('site-card-landingBasin-enter')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey<String>('b1')));
    await tester.pump();
    repository.delayNextSave = true;
    await tester.tap(find.byKey(const ValueKey<String>('b2')));
    await repository.saveStarted.future;
    repository.allowSave.completeError(StateError('save failed'));
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('Action failed.'), findsOneWidget);
    expect(
      shellHandles(
        tester,
      ).controller.state.docks[MiningPlanetId.homeworld]![DockBayId.b2],
      RigTier.t1,
      reason: 'merge did not persist',
    );
    expect(
      find.bySemanticsLabel('Dock bay B1: Selected T1 rig.'),
      findsOneWidget,
    );
  });

  testWidgets('dock selection clears when leaving Mine Site', (tester) async {
    // Arrange two unlocked sites so a selection can be exercised across a
    // site boundary.
    final initial = MiningSave.initial(nowUtc: _start);
    final repository = CountingMiningSaveRepository();
    await repository.save(
      initial.copyWith(
        sites: {
          ...initial.sites,
          MiningSiteId.carbonRidge: initial.sites[MiningSiteId.carbonRidge]!
              .copyWith(stage: MiningSiteStage.built),
        },
      ),
    );
    await pumpShell(tester, repository: repository);

    // Enter site A and select a dock rig.
    await tester.tap(find.byKey(const Key('site-card-landingBasin-enter')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey<String>('b1')));
    await tester.pump();

    // Back to Site Deck, then enter site B and tap a legal cell without
    // selecting again.
    await tester.tap(find.byKey(const Key('mine-site-back')));
    await tester.pump();
    final enterCarbonRidge = find.byKey(
      const Key('site-card-carbonRidge-enter'),
    );
    await tester.ensureVisible(enterCarbonRidge);
    await tester.pump();
    await tester.tap(enterCarbonRidge);
    await tester.pump();
    await tapGridCell(tester, _carbonRidgeCell);
    await tester.pump(const Duration(milliseconds: 300));

    final state = shellHandles(tester).controller.state;
    expect(state.sites[MiningSiteId.carbonRidge]!.rigPlacements, isEmpty);
    expect(find.text('Select a rig from the dock.'), findsOneWidget);
  });

  testWidgets(
    'spawn finishing after leaving Mine Site keeps the selection cleared',
    (tester) async {
      final initial = MiningSave.initial(nowUtc: _start);
      final repository = DelayedMiningSaveRepository();
      await repository.save(
        initial.copyWith(
          sites: {
            ...initial.sites,
            MiningSiteId.carbonRidge: initial.sites[MiningSiteId.carbonRidge]!
                .copyWith(stage: MiningSiteStage.built),
          },
        ),
      );
      await pumpShell(tester, repository: repository);

      await tester.tap(find.byKey(const Key('site-card-landingBasin-enter')));
      await tester.pump();
      repository.delayNextSave = true;
      await tester.tap(find.byKey(const Key('fleet-dock-spawn')));
      await repository.saveStarted.future;

      // Leaving while persistence is in flight must not let the pending
      // success callback restore a hidden selection on the Site Deck.
      await tester.tap(find.byKey(const Key('mine-site-back')));
      await tester.pump();
      expect(find.byKey(const Key('site-deck-scroll')), findsOneWidget);
      repository.allowSave.complete();
      await tester.pump(const Duration(milliseconds: 300));

      expect(
        shellHandles(
          tester,
        ).controller.state.docks[MiningPlanetId.homeworld]![DockBayId.b3],
        RigTier.t1,
        reason: 'spawn persisted after the exit',
      );

      final enterCarbonRidge = find.byKey(
        const Key('site-card-carbonRidge-enter'),
      );
      await tester.ensureVisible(enterCarbonRidge);
      await tester.pump();
      await tester.tap(enterCarbonRidge);
      await tester.pump();
      await tapGridCell(tester, _carbonRidgeCell);
      await tester.pump(const Duration(milliseconds: 300));

      expect(
        shellHandles(
          tester,
        ).controller.state.sites[MiningSiteId.carbonRidge]!.rigPlacements,
        isEmpty,
      );
      expect(find.text('Select a rig from the dock.'), findsOneWidget);
    },
  );

  testWidgets(
    'merge finishing after leaving Mine Site keeps the selection cleared',
    (tester) async {
      final initial = MiningSave.initial(nowUtc: _start);
      final repository = DelayedMiningSaveRepository();
      await repository.save(
        initial.copyWith(
          sites: {
            ...initial.sites,
            MiningSiteId.carbonRidge: initial.sites[MiningSiteId.carbonRidge]!
                .copyWith(stage: MiningSiteStage.built),
          },
        ),
      );
      await pumpShell(tester, repository: repository);

      await tester.tap(find.byKey(const Key('site-card-landingBasin-enter')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey<String>('b1')));
      await tester.pump();
      repository.delayNextSave = true;
      await tester.tap(find.byKey(const ValueKey<String>('b2')));
      await repository.saveStarted.future;

      // Leaving while persistence is in flight must not let the pending
      // success callback restore a hidden selection on the Site Deck.
      await tester.tap(find.byKey(const Key('mine-site-back')));
      await tester.pump();
      expect(find.byKey(const Key('site-deck-scroll')), findsOneWidget);
      repository.allowSave.complete();
      await tester.pump(const Duration(milliseconds: 300));

      expect(
        shellHandles(
          tester,
        ).controller.state.docks[MiningPlanetId.homeworld]![DockBayId.b2],
        RigTier.t2,
        reason: 'merge persisted after the exit',
      );

      final enterCarbonRidge = find.byKey(
        const Key('site-card-carbonRidge-enter'),
      );
      await tester.ensureVisible(enterCarbonRidge);
      await tester.pump();
      await tester.tap(enterCarbonRidge);
      await tester.pump();
      await tapGridCell(tester, _carbonRidgeCell);
      await tester.pump(const Duration(milliseconds: 300));

      expect(
        shellHandles(
          tester,
        ).controller.state.sites[MiningSiteId.carbonRidge]!.rigPlacements,
        isEmpty,
      );
      expect(find.text('Select a rig from the dock.'), findsOneWidget);
    },
  );

  testWidgets('Mine Site deploys and recalls through the controller', (
    tester,
  ) async {
    final repository = CountingMiningSaveRepository();
    await repository.save(deployedLandingState(_start));
    final effects = FakeBackgroundMusicPlayer();
    final audio = AudioManager(
      backgroundMusicPlayer: FakeBackgroundMusicPlayer(),
      soundEffectPlayer: effects,
    );
    addTearDown(audio.dispose);
    await pumpShell(tester, repository: repository, audioManager: audio);

    await tester.tap(find.byKey(const Key('site-card-landingBasin-enter')));
    await tester.pump();
    await tapGridCell(tester, landingRigCell);
    await tester.pump(const Duration(milliseconds: 300));

    var state = shellHandles(tester).controller.state;
    expect(state.sites[MiningSiteId.landingBasin]!.rigPlacements, isEmpty);
    expect(state.docks[MiningPlanetId.homeworld]![DockBayId.b1], RigTier.t1);
    expect(find.text('Rig recalled.'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey<String>('b1')));
    await tester.pump();
    await tapGridCell(tester, landingRigCell);
    await tester.pump(const Duration(milliseconds: 300));

    state = shellHandles(tester).controller.state;
    expect(state.sites[MiningSiteId.landingBasin]!.rigPlacements, [
      MiningRigPlacement(tier: RigTier.t1, cell: landingRigCell),
    ]);
    expect(state.docks[MiningPlanetId.homeworld]![DockBayId.b1], isNull);
    expect(find.text('Rig deployed.'), findsOneWidget);
    expect(tester.takeException(), isNull);
    expect(effects.playedAssets, [
      'audio/tap.wav',
      'audio/tap.wav',
      'audio/rig.wav',
      'audio/tap.wav',
      'audio/rig.wav',
    ]);
  });

  testWidgets('a reusable full shell workflow covers the progressive map', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final clock = TestClock(_start);
    final repository = CountingMiningSaveRepository();
    await repository.save(workflowStartState(_start));
    await pumpShell(
      tester,
      repository: repository,
      clock: clock,
      viewport: const Size(390, 844),
    );

    final handles = shellHandles(tester);
    var state = handles.controller.state;
    final content = MiningContentRegistry.stellarMining();
    final landing = state.sites[MiningSiteId.landingBasin]!;
    expect(landing.isBuilt, isTrue);
    expect(landing.commissioned, isFalse);
    expect(landing.rigPlacements, isEmpty);

    await tester.tap(find.byKey(const Key('site-card-landingBasin-enter')));
    await tester.pump();

    // A fresh Landing Basin exposes pockets only; every deeper band is locked
    // and the rail carries the same derived exhaustion count.
    expect(find.byKey(const Key('mining-band-lock-seams')), findsOneWidget);
    expect(find.byKey(const Key('mining-band-lock-lodes')), findsOneWidget);
    expect(
      find.bySemanticsLabel(
        'Jump to Seams band. Exhaust 2 pockets to dig deeper · 0/2',
      ),
      findsOneWidget,
    );
    expect(
      find.bySemanticsLabel(
        'Jump to Lodes band. Exhaust 2 pockets to dig deeper · 0/2',
      ),
      findsOneWidget,
    );

    // Spawn a T1 (the fresh save's b1/b2 stay untouched), then deploy it on
    // the right-edge bottom pocket after a physical scroll.
    var saves = repository.saveCount;
    await tester.tap(find.byKey(const Key('fleet-dock-spawn')));
    await tester.pump(const Duration(milliseconds: 300));
    state = handles.controller.state;
    expect(state.docks[MiningPlanetId.homeworld]![DockBayId.b3], RigTier.t1);
    expect(state.cash, 375);
    expect(repository.saveCount, saves + 1);

    saves = repository.saveCount;
    await tapGridCell(tester, _workflowPocketCell);
    await tester.pump(const Duration(milliseconds: 300));
    state = handles.controller.state;
    expect(state.sites[MiningSiteId.landingBasin]!.rigPlacements, [
      const MiningRigPlacement(tier: RigTier.t1, cell: _workflowPocketCell),
    ]);
    expect(state.sites[MiningSiteId.landingBasin]!.commissioned, isFalse);
    expect(state.docks[MiningPlanetId.homeworld]![DockBayId.b3], isNull);
    expect(repository.saveCount, saves + 1);
    expect(
      find.bySemanticsLabel(
        RegExp(r'T1 rig at \(7,21\) mining deposit \(7,20\)'),
      ),
      findsOneWidget,
    );

    // Select a dock T1, then reject the shared-adjacency gap as ordinary
    // feedback: no exception, no lost rig, cash, or save.
    await tester.tap(find.byKey(const ValueKey<String>('b1')));
    await tester.pump();
    expect(
      find.bySemanticsLabel('Dock bay B1: Selected T1 rig.'),
      findsOneWidget,
    );
    saves = repository.saveCount;
    await tapGridCell(tester, _workflowAmbiguousCell);
    await tester.pump(const Duration(milliseconds: 300));
    expect(
      find.text('Place the rig next to a single resource.'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
    state = handles.controller.state;
    expect(state.sites[MiningSiteId.landingBasin]!.rigPlacements, hasLength(1));
    expect(state.docks[MiningPlanetId.homeworld]![DockBayId.b1], RigTier.t1);
    expect(state.cash, 375);
    expect(repository.saveCount, saves);

    // The locked lode is an ordinary rejection while the same rig stays
    // selected: depth comes from digging, not from research.
    await tapGridCell(tester, _workflowLodeCell);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Exhaust 2 pockets to dig deeper · 0/2'), findsWidgets);
    expect(tester.takeException(), isNull);
    state = handles.controller.state;
    expect(state.sites[MiningSiteId.landingBasin]!.rigPlacements, hasLength(1));
    expect(state.docks[MiningPlanetId.homeworld]![DockBayId.b1], RigTier.t1);
    expect(repository.saveCount, saves);

    // Staff a second distinct pocket: two staffed sites are legal before
    // either is commissioned.
    saves = repository.saveCount;
    await tapGridCell(tester, _workflowSecondPocketCell);
    await tester.pump(const Duration(milliseconds: 300));
    state = handles.controller.state;
    expect(state.sites[MiningSiteId.landingBasin]!.rigPlacements, hasLength(2));
    expect(state.sites[MiningSiteId.landingBasin]!.commissioned, isFalse);
    expect(state.docks[MiningPlanetId.homeworld]![DockBayId.b1], isNull);
    expect(state.cash, 375);
    expect(repository.saveCount, saves + 1);

    // Research Surveying 1 through the real Technology sheet. The gate is
    // the unlocked site, so an uncommissioned staffed Landing Basin allows
    // the purchase.
    final scrollable = find
        .descendant(
          of: find.byKey(const Key('mining-grid-scroll')),
          matching: find.byType(Scrollable),
        )
        .first;
    double scrollPixels() =>
        tester.state<ScrollableState>(scrollable).position.pixels;
    final beforeResearch = scrollPixels();
    await tester.tap(find.byKey(const Key('mining-nav-technology')));
    await pumpSheet(tester);
    expect(find.byKey(const Key('mining-technology-sheet')), findsOneWidget);
    await tester.tap(find.byKey(const Key('technology-track-surveying')));
    await tester.pump();
    saves = repository.saveCount;
    await tester.tap(find.byKey(const Key('mining-technology-buy-surveying')));
    await tester.pump(const Duration(milliseconds: 400));
    state = handles.controller.state;
    expect(state.technology.surveying, 1);
    expect(state.cash, 75);
    expect(repository.saveCount, saves + 1);

    await tester.tap(find.bySemanticsLabel('Close Technology'));
    await pumpSheet(tester);
    expect(find.byKey(const Key('mining-technology-sheet')), findsNothing);

    // Research neither opens a band nor reframes the map.
    expect(scrollPixels(), beforeResearch);
    expect(find.byKey(const Key('mining-band-lock-seams')), findsOneWidget);
    expect(find.byKey(const Key('mining-band-lock-lodes')), findsOneWidget);
    expect(
      find.bySemanticsLabel(
        'Jump to Seams band. Exhaust 2 pockets to dig deeper · 0/2',
      ),
      findsOneWidget,
    );
    expect(
      find.bySemanticsLabel(
        'Jump to Lodes band. Exhaust 2 pockets to dig deeper · 0/2',
      ),
      findsOneWidget,
    );

    // Both distinct pockets dry after exactly 60 s at the authored pocket
    // drain (600 HP / 10 HP per second); two distinct exhaustions open the
    // seams.
    clock.now = clock.now.add(const Duration(seconds: 60));
    await tester.pump(const Duration(seconds: 1));
    state = handles.controller.state;
    expect(
      state.sites[MiningSiteId.landingBasin]!.mines
          .where((mine) => mine.everExhausted)
          .length,
      2,
    );
    expect(find.byKey(const Key('mining-band-lock-seams')), findsNothing);
    expect(find.byKey(const Key('mining-band-lock-lodes')), findsOneWidget);
    expect(find.bySemanticsLabel('Jump to Seams band'), findsOneWidget);
    expect(
      find.bySemanticsLabel(
        'Jump to Lodes band. Exhaust 2 seams to dig deeper · 0/2',
      ),
      findsOneWidget,
    );

    // Sell the pocket cargo, then reuse both starter rigs on two distinct
    // seams.
    await tester.tap(find.byKey(const Key('mine-site-sell')));
    await tester.pump(const Duration(milliseconds: 300));
    state = handles.controller.state;
    expect(state.cash, 135);
    await tapGridCell(tester, _workflowPocketCell);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.byKey(const ValueKey<String>('b1')));
    await tester.pump();
    await tapGridCell(tester, _workflowSeamCell);
    await tester.pump(const Duration(milliseconds: 300));
    await tapGridCell(tester, _workflowSecondPocketCell);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.byKey(const ValueKey<String>('b1')));
    await tester.pump();
    await tapGridCell(tester, _workflowSecondSeamCell);
    await tester.pump(const Duration(milliseconds: 300));
    state = handles.controller.state;
    expect(state.sites[MiningSiteId.landingBasin]!.rigPlacements, hasLength(2));
    expect(
      state.sites[MiningSiteId.landingBasin]!.rigPlacements.map(
        (placement) => placement.cell,
      ),
      containsAll([_workflowSeamCell, _workflowSecondSeamCell]),
    );

    // Two distinct seams dry after 270 s (2700 HP / 10 per second), so at
    // this 360 s mark both are dry and the lodes are open.
    clock.now = clock.now.add(const Duration(seconds: 360));
    await tester.pump(const Duration(seconds: 1));
    state = handles.controller.state;
    expect(
      state.sites[MiningSiteId.landingBasin]!.mines
          .where((mine) => mine.everExhausted)
          .length,
      4,
    );
    expect(find.byKey(const Key('mining-band-lock-lodes')), findsNothing);
    expect(
      find.byKey(const Key('mining-band-lock-motherlode')),
      findsOneWidget,
    );
    expect(find.bySemanticsLabel('Jump to Lodes band'), findsOneWidget);
    expect(
      find.bySemanticsLabel(
        'Jump to Motherlode band. Exhaust 2 lodes to dig deeper · 0/2',
      ),
      findsOneWidget,
    );

    // Rail navigation moves to the newly opened band.
    await tester.tap(find.byKey(const Key('mining-depth-rail-lodes')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(scrollPixels(), isNot(beforeResearch));
    // The raw label-row target would park right-column lode centres under
    // the portrait rail. These destination assertions are the clearance
    // check; the deployment below is the behavioral check. Both asserted
    // cells are legal perimeter cells of the rightmost lode.
    expect(
      deployableMiningCells(
        MiningContentRegistry.stellarMining().site(MiningSiteId.landingBasin),
        openBands: 3,
      ),
      containsAll(const [MiningGridCell(11, 8), MiningGridCell(11, 12)]),
      reason: 'both right-column lode perimeter cells must be legal',
    );
    final surface = tester.getRect(
      find.byKey(const Key('mining-grid-surface')),
    );
    final cellSize = surface.width / MiningContentRegistry.mineGridWidth;
    final railTargets = [
      for (final band in MiningBand.values)
        tester.getRect(find.byKey(Key('mining-depth-rail-${band.name}'))),
    ];
    final mapRect = tester.getRect(find.byKey(const Key('mining-grid-map')));
    for (final cell in const [MiningGridCell(11, 8), MiningGridCell(11, 12)]) {
      final center =
          surface.topLeft +
          Offset((cell.x + .5) * cellSize, (cell.y + .5) * cellSize);
      expect(
        mapRect.contains(center),
        isTrue,
        reason: 'lode cell $cell centre $center must be visible in $mapRect',
      );
      for (final target in railTargets) {
        expect(
          target.contains(center),
          isFalse,
          reason: 'rail target $target covers lode cell $cell centre $center',
        );
      }
    }

    final lodeRect = Rect.fromLTWH(
      surface.left + _workflowLodeCell.x * cellSize,
      surface.top + _workflowLodeCell.y * cellSize,
      cellSize,
      cellSize,
    );
    final cargo = tester.getRect(find.byKey(const Key('mine-site-cargo')));
    final back = tester.getRect(find.byKey(const Key('mine-site-back')));
    final cashChip = tester.getRect(find.byKey(const Key('mining-cash-chip')));
    final sell = tester.getRect(
      find
          .ancestor(
            of: find.byKey(const Key('mine-site-sell')),
            matching: find.byType(Column),
          )
          .first,
    );
    final clearTop = math.max(
      mapRect.top + 8,
      math.max(cargo.bottom + 8, back.bottom + 8),
    );
    final clearBottom = math.min(mapRect.bottom - 12, sell.top - 2);
    expect(lodeRect.top, greaterThanOrEqualTo(clearTop));
    expect(lodeRect.bottom, lessThanOrEqualTo(clearBottom));
    for (final chrome in [...railTargets, sell, cargo, back, cashChip]) {
      expect(
        lodeRect.overlaps(chrome),
        isFalse,
        reason: 'deployment cell $lodeRect overlaps chrome $chrome',
      );
    }

    // Sell the seam cargo, recall one dry seam rig, and deploy it on the
    // now-open lode. The site is still uncommissioned.
    await tester.tap(find.byKey(const Key('mine-site-sell')));
    await tester.pump(const Duration(milliseconds: 300));
    expect(handles.controller.state.cash, 675);
    await tapGridCell(tester, _workflowSeamCell);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.byKey(const ValueKey<String>('b1')));
    await tester.pump();
    saves = repository.saveCount;
    await tapGridCell(tester, _workflowLodeCell);
    await tester.pump(const Duration(milliseconds: 300));
    state = handles.controller.state;
    expect(state.sites[MiningSiteId.landingBasin]!.rigPlacements, hasLength(2));
    expect(state.sites[MiningSiteId.landingBasin]!.commissioned, isFalse);
    expect(state.docks[MiningPlanetId.homeworld]![DockBayId.b1], isNull);
    expect(state.cash, 675);
    expect(repository.saveCount, saves + 1);

    // Accrue both producers, sell once, and verify the persisted result.
    clock.now = clock.now.add(const Duration(minutes: 5));
    await tester.pump(const Duration(seconds: 1));
    state = handles.controller.state;
    expect(
      state.storedCargo(content, MiningPlanetId.homeworld),
      greaterThan(0),
    );
    final cashBeforeSale = state.cash;
    saves = repository.saveCount;
    await tester.tap(find.byKey(const Key('mine-site-sell')));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.textContaining('Sold '), findsOneWidget);
    state = handles.controller.state;
    expect(state.storedCargo(content, MiningPlanetId.homeworld), 0);
    expect(state.cash, greaterThan(cashBeforeSale));
    expect(repository.saveCount, saves + 1);

    // Reload through a second repository and shell: controller-owned
    // persistence restores the researched level, both rigs, and the sale.
    final sold = state;
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    final reloadedRepository = CountingMiningSaveRepository();
    await pumpShell(
      tester,
      repository: reloadedRepository,
      clock: clock,
      viewport: const Size(390, 844),
    );
    final reloaded = shellHandles(tester).controller.state;
    expect(
      reloaded.sites[MiningSiteId.landingBasin]!.rigPlacements,
      sold.sites[MiningSiteId.landingBasin]!.rigPlacements,
    );
    expect(reloaded.technology.surveying, 1);
    expect(reloaded.cash, sold.cash);
    expect(reloaded.storedCargo(content, MiningPlanetId.homeworld), 0);
    expect(reloaded.sites[MiningSiteId.landingBasin]!.commissioned, isFalse);
    expect(shellHandles(tester).controller.recoveredFromInvalidSave, isFalse);
    expect(find.byKey(const Key('site-deck-scroll')), findsOneWidget);
    expect(tester.takeException(), isNull);
    semantics.dispose();
  });

  testWidgets('Mine Site upgrades a placed rig with a matching dock rig', (
    tester,
  ) async {
    final repository = CountingMiningSaveRepository();
    await repository.save(deployedLandingState(_start));
    final effects = FakeBackgroundMusicPlayer();
    final audio = AudioManager(
      backgroundMusicPlayer: FakeBackgroundMusicPlayer(),
      soundEffectPlayer: effects,
    );
    addTearDown(audio.dispose);
    await pumpShell(tester, repository: repository, audioManager: audio);

    await tester.tap(find.byKey(const Key('site-card-landingBasin-enter')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey<String>('b2')));
    await tester.pump();
    await tapGridCell(tester, landingRigCell);
    await tester.pump(const Duration(milliseconds: 300));

    var state = shellHandles(tester).controller.state;
    expect(state.sites[MiningSiteId.landingBasin]!.rigPlacements, [
      MiningRigPlacement(tier: RigTier.t2, cell: landingRigCell),
    ]);
    expect(state.docks[MiningPlanetId.homeworld]![DockBayId.b2], isNull);
    expect(find.text('Rig upgraded.'), findsOneWidget);

    await tapGridCell(tester, _freeLandingDeployCell);
    await tester.pump(const Duration(milliseconds: 300));
    state = shellHandles(tester).controller.state;
    expect(state.sites[MiningSiteId.landingBasin]!.rigPlacements, hasLength(1));
    expect(find.text('Select a rig from the dock.'), findsOneWidget);
    expect(effects.playedAssets, [
      'audio/tap.wav',
      'audio/tap.wav',
      'audio/tap.wav',
      'audio/merge.wav',
      'audio/reject.wav',
    ]);
  });

  testWidgets('a mismatched dock rig cannot upgrade a placed rig', (
    tester,
  ) async {
    final base = deployedLandingState(_start);
    final repository = CountingMiningSaveRepository();
    await repository.save(
      base.copyWith(
        docks: {
          ...base.docks,
          MiningPlanetId.homeworld: {
            ...base.docks[MiningPlanetId.homeworld]!,
            DockBayId.b2: RigTier.t2,
          },
        },
      ),
    );
    final effects = FakeBackgroundMusicPlayer();
    final audio = AudioManager(
      backgroundMusicPlayer: FakeBackgroundMusicPlayer(),
      soundEffectPlayer: effects,
    );
    addTearDown(audio.dispose);
    await pumpShell(tester, repository: repository, audioManager: audio);

    await tester.tap(find.byKey(const Key('site-card-landingBasin-enter')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey<String>('b2')));
    await tester.pump();
    await tapGridCell(tester, landingRigCell);
    await tester.pump(const Duration(milliseconds: 300));

    final state = shellHandles(tester).controller.state;
    expect(state.sites[MiningSiteId.landingBasin]!.rigPlacements, [
      MiningRigPlacement(tier: RigTier.t1, cell: landingRigCell),
    ]);
    expect(state.docks[MiningPlanetId.homeworld]![DockBayId.b2], RigTier.t2);
    expect(find.text('Rigs must be the same tier.'), findsOneWidget);
    expect(effects.playedAssets, [
      'audio/tap.wav',
      'audio/tap.wav',
      'audio/tap.wav',
      'audio/reject.wav',
    ]);
  });

  testWidgets('BUILD buys the displayed tier through the existing spawn path', (
    tester,
  ) async {
    final repository = CountingMiningSaveRepository();
    // A staffed landing holds the seeded cargo (a rig-less site has zero
    // capacity, so the load would clamp it away); it funds the T5 purchase
    // added at the end of this test.
    final base = MiningSave.initial(nowUtc: _start);
    await repository.save(
      base.copyWith(
        sites: {
          ...base.sites,
          MiningSiteId.landingBasin: base.sites[MiningSiteId.landingBasin]!
              .copyWith(
                storedAmount: 115,
                rigPlacements: [
                  MiningRigPlacement(tier: RigTier.t1, cell: landingRigCell),
                ],
              ),
        },
      ),
    );
    final effects = FakeBackgroundMusicPlayer();
    final audio = AudioManager(
      backgroundMusicPlayer: FakeBackgroundMusicPlayer(),
      soundEffectPlayer: effects,
    );
    addTearDown(audio.dispose);
    await pumpShell(tester, repository: repository, audioManager: audio);

    await tester.tap(find.byKey(const Key('site-card-landingBasin-enter')));
    await tester.pump();

    final pill = find.byKey(const Key('fleet-dock-build'));
    expect(pill, findsOneWidget);
    expect(find.text('BUILD T3 · 100'), findsOneWidget);
    await tester.tap(pill);
    await tester.pump(const Duration(milliseconds: 300));

    var state = shellHandles(tester).controller.state;
    expect(state.cash, 0);
    expect(state.docks[MiningPlanetId.homeworld]![DockBayId.b3], RigTier.t3);
    expect(find.text('T3 rig spawned.'), findsOneWidget);

    await tapGridCell(tester, _freeLandingDeployCell);
    await tester.pump(const Duration(milliseconds: 300));
    state = shellHandles(tester).controller.state;
    expect(
      state.sites[MiningSiteId.landingBasin]!.rigPlacements,
      contains(
        MiningRigPlacement(tier: RigTier.t3, cell: _freeLandingDeployCell),
      ),
    );
    expect(effects.playedAssets, [
      'audio/tap.wav',
      'audio/tap.wav',
      'audio/rig.wav',
      'audio/rig.wav',
    ]);

    // Selling the seeded cargo funds a first T5 purchase; the controller
    // owns the copy for explicit purchases too.
    await tester.tap(find.byKey(const Key('mine-site-sell')));
    await tester.pump(const Duration(milliseconds: 300));
    final sold = shellHandles(tester).controller.state;
    expect(sold.cash, 460);
    expect(sold.sites[MiningSiteId.landingBasin]!.storedAmount, 0);

    final pillT5 = find.text('BUILD T5 · 400');
    expect(pillT5, findsOneWidget);
    await tester.tap(pillT5);
    await tester.pump(const Duration(milliseconds: 300));

    state = shellHandles(tester).controller.state;
    expect(state.cash, 60);
    expect(state.docks[MiningPlanetId.homeworld]![DockBayId.b3], RigTier.t5);
    expect(find.text('T5 rig spawned.'), findsOneWidget);

    // The planet's first T5 flips the next default Spawn offer to T2.
    await tester.tap(find.byKey(const Key('fleet-dock-spawn')));
    await tester.binding.idle();
    await tester.pump(const Duration(milliseconds: 300));

    state = shellHandles(tester).controller.state;
    expect(state.cash, 10);
    expect(state.docks[MiningPlanetId.homeworld]![DockBayId.b4], RigTier.t2);
    expect(find.text('T2 rig spawned.'), findsOneWidget);
  });

  testWidgets('Mine Site sells active-planet cargo and reports revenue', (
    tester,
  ) async {
    final repository = CountingMiningSaveRepository();
    await repository.save(deployedLandingState(_start, cargo: 10));
    final effects = FakeBackgroundMusicPlayer();
    final audio = AudioManager(
      backgroundMusicPlayer: FakeBackgroundMusicPlayer(),
      soundEffectPlayer: effects,
    );
    addTearDown(audio.dispose);
    await pumpShell(tester, repository: repository, audioManager: audio);

    await tester.tap(find.byKey(const Key('site-card-landingBasin-enter')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('mine-site-sell')));
    await tester.pump(const Duration(milliseconds: 300));

    final state = shellHandles(tester).controller.state;
    expect(state.cash, 140);
    expect(state.sites[MiningSiteId.landingBasin]!.storedAmount, 0);
    expect(find.text('Sold 40 cash.'), findsOneWidget);
    expect(effects.playedAssets, [
      'audio/tap.wav',
      'audio/tap.wav',
      'audio/sale.wav',
    ]);
  });

  testWidgets('Site Deck sells active-planet cargo and reports revenue', (
    tester,
  ) async {
    final repository = CountingMiningSaveRepository();
    await repository.save(deployedLandingState(_start, cargo: 10));
    final effects = FakeBackgroundMusicPlayer();
    final audio = AudioManager(
      backgroundMusicPlayer: FakeBackgroundMusicPlayer(),
      soundEffectPlayer: effects,
    );
    addTearDown(audio.dispose);
    await pumpShell(tester, repository: repository, audioManager: audio);

    final sell = find.byKey(const Key('site-deck-sell'));
    expect(sell, findsOneWidget);
    expect(tester.widget<OutlinedButton>(sell).onPressed, isNotNull);
    expect(
      find.bySemanticsLabel('Sell all cargo for 40 cash.'),
      findsOneWidget,
    );

    await tester.tap(sell);
    await tester.pump(const Duration(milliseconds: 300));

    final state = shellHandles(tester).controller.state;
    expect(state.cash, 140);
    expect(state.sites[MiningSiteId.landingBasin]!.storedAmount, 0);
    expect(find.byKey(const Key('site-deck-scroll')), findsOneWidget);
    expect(find.byKey(const Key('mining-grid-surface')), findsNothing);
    expect(find.text('Sold 40 cash.'), findsOneWidget);
    expect(
      effects.playedAssets.where((path) => path == 'audio/sale.wav'),
      hasLength(1),
    );
    expect(effects.playedAssets, ['audio/tap.wav', 'audio/sale.wav']);
  });

  testWidgets('Site Deck sells cargo across every unlocked planet', (
    tester,
  ) async {
    final repository = CountingMiningSaveRepository();
    final seeded = multiProducerState(_start);
    await repository.save(
      seeded.copyWith(
        sites: {
          ...seeded.sites,
          MiningSiteId.landingBasin: seeded.sites[MiningSiteId.landingBasin]!
              .copyWith(storedAmount: 10),
        },
      ),
    );
    final effects = FakeBackgroundMusicPlayer();
    final audio = AudioManager(
      backgroundMusicPlayer: FakeBackgroundMusicPlayer(),
      soundEffectPlayer: effects,
    );
    addTearDown(audio.dispose);
    await pumpShell(tester, repository: repository, audioManager: audio);

    final sell = find.byKey(const Key('site-deck-sell'));
    expect(sell, findsOneWidget);
    expect(tester.widget<OutlinedButton>(sell).onPressed, isNotNull);
    expect(
      find.bySemanticsLabel('Sell all cargo for 3,640 cash.'),
      findsOneWidget,
    );
    expect(
      tester
          .widget<MiningCargoGauge>(find.byKey(const Key('mining-cargo-gauge')))
          .projectedValue,
      40,
    );

    await tester.tap(sell);
    await tester.pump(const Duration(milliseconds: 300));

    final state = shellHandles(tester).controller.state;
    expect(state.cash, 3640);
    expect(state.sites[MiningSiteId.landingBasin]!.storedAmount, 0);
    expect(state.sites[MiningSiteId.frozenBasin]!.storedAmount, 0);
    expect(find.text('Sold 3,640 cash.'), findsOneWidget);
    expect(
      effects.playedAssets.where((path) => path == 'audio/sale.wav'),
      hasLength(1),
    );
  });

  testWidgets('a zero-revenue sale that only keeps reports kept in stockpile', (
    tester,
  ) async {
    final repository = CountingMiningSaveRepository();
    final seeded = deployedLandingState(_start, cargo: 1);
    await repository.save(
      seeded.copyWith(keep: {...seeded.keep, ResourceType.gold: 1}),
    );
    final effects = FakeBackgroundMusicPlayer();
    final audio = AudioManager(
      backgroundMusicPlayer: FakeBackgroundMusicPlayer(),
      soundEffectPlayer: effects,
    );
    addTearDown(audio.dispose);
    await pumpShell(tester, repository: repository, audioManager: audio);

    final sell = find.byKey(const Key('site-deck-sell'));
    expect(sell, findsOneWidget);
    expect(tester.widget<OutlinedButton>(sell).onPressed, isNotNull);
    expect(
      find.bySemanticsLabel('Sell for 0 cash, keep 1 Gold.'),
      findsOneWidget,
    );

    await tester.tap(sell);
    await tester.pump(const Duration(milliseconds: 300));

    final state = shellHandles(tester).controller.state;
    expect(state.cash, 100);
    expect(state.sites[MiningSiteId.landingBasin]!.storedAmount, 0);
    expect(state.stock[ResourceType.gold], 1);
    expect(find.text('Kept in stockpile.'), findsOneWidget);
    expect(
      effects.playedAssets.where((path) => path == 'audio/sale.wav'),
      hasLength(1),
    );
  });

  testWidgets('a busy Site Deck sell ignores a second tap and sells once', (
    tester,
  ) async {
    final repository = DelayedMiningSaveRepository();
    await repository.save(deployedLandingState(_start, cargo: 10));
    final effects = FakeBackgroundMusicPlayer();
    final audio = AudioManager(
      backgroundMusicPlayer: FakeBackgroundMusicPlayer(),
      soundEffectPlayer: effects,
    );
    addTearDown(audio.dispose);
    await pumpShell(tester, repository: repository, audioManager: audio);

    final sell = find.byKey(const Key('site-deck-sell'));
    repository.delayNextSave = true;
    await tester.tap(sell);
    await repository.saveStarted.future;
    await tester.pump();

    expect(tester.widget<OutlinedButton>(sell).onPressed, isNull);
    expect(
      find.ancestor(
        of: sell,
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is Semantics &&
              widget.properties.label == 'Finishing previous action…',
        ),
      ),
      findsOneWidget,
    );

    await tester.tap(sell, warnIfMissed: false);
    repository.allowSave.complete();
    await tester.pump(const Duration(milliseconds: 300));

    final state = shellHandles(tester).controller.state;
    expect(state.cash, 140);
    expect(state.sites[MiningSiteId.landingBasin]!.storedAmount, 0);
    expect(find.text('Sold 40 cash.'), findsOneWidget);
    expect(find.text('No cargo to sell.'), findsNothing);
    expect(find.text('Sale failed.'), findsNothing);
    expect(
      effects.playedAssets.where((path) => path == 'audio/sale.wav'),
      hasLength(1),
    );
    expect(effects.playedAssets, ['audio/tap.wav', 'audio/sale.wav']);
  });

  testWidgets('blocked occupied cell tap shows its disabled reason', (
    tester,
  ) async {
    final repository = CountingMiningSaveRepository();
    await repository.save(deployedLandingState(_start, cargo: 150));
    final effects = FakeBackgroundMusicPlayer();
    final audio = AudioManager(
      backgroundMusicPlayer: FakeBackgroundMusicPlayer(),
      soundEffectPlayer: effects,
    );
    addTearDown(audio.dispose);
    await pumpShell(tester, repository: repository, audioManager: audio);

    await tester.tap(find.byKey(const Key('site-card-landingBasin-enter')));
    await tester.pump();
    await tapGridCell(tester, landingRigCell);
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('Sell cargo before recalling this rig.'), findsOneWidget);
    expect(effects.playedAssets, [
      'audio/tap.wav',
      'audio/tap.wav',
      'audio/reject.wav',
    ]);
  });

  testWidgets('busy node tap explains the pending action without mutating', (
    tester,
  ) async {
    final repository = DelayedMiningSaveRepository();
    await repository.save(MiningSave.initial(nowUtc: _start));
    repository.delayNextSave = true;
    await pumpShell(tester, repository: repository);

    await tester.tap(find.byKey(const Key('site-card-landingBasin-enter')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('fleet-dock-spawn')));
    await repository.saveStarted.future;
    await tester.pump();

    expect(shellHandles(tester).controller.isBusy, isTrue);
    expect(repository.saveCount, 2);
    try {
      await tapGridCell(tester, landingRigCell);
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('Finishing previous action…'), findsOneWidget);
    } finally {
      repository.allowSave.complete();
      await tester.pump(const Duration(milliseconds: 300));
    }
    expect(repository.saveCount, 2);
  });

  testWidgets(
    'reduced motion shows Mine Site sale feedback settled instantly',
    (tester) async {
      final handle = tester.ensureSemantics();
      final repository = CountingMiningSaveRepository();
      await repository.save(deployedLandingState(_start, cargo: 10));
      await pumpShell(
        tester,
        repository: repository,
        disableAnimations: true,
        useViewSafeArea: true,
      );

      await showSaleFeedback(tester, settle: Duration.zero);

      // First rendered frame: reduced motion shows the settled, fully
      // opaque panel immediately — no fade, slide, or delayed entrance.
      expectThemedResultPanel(tester, find.textContaining('Sold'));
      expectPanelFullyVisible(tester);
      final settled = tester.getRect(_resultPanel);

      // Short intervals after the first frame: geometry and visibility never
      // change, so no fade in either direction can be running.
      await tester.pump(const Duration(milliseconds: 16));
      expect(tester.getRect(_resultPanel), settled);
      expectPanelFullyVisible(tester);
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.getRect(_resultPanel), settled);
      expectPanelFullyVisible(tester);
      handle.dispose();
    },
  );

  for (final size in const [Size(360, 640), Size(390, 844)]) {
    final label = '${size.width.toInt()}x${size.height.toInt()}';

    testWidgets('success feedback is a themed result panel at $label', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      final repository = CountingMiningSaveRepository();
      await repository.save(deployedLandingState(_start, cargo: 10));
      await pumpShell(
        tester,
        repository: repository,
        viewport: size,
        useViewSafeArea: true,
      );

      await tester.tap(find.byKey(const Key('site-card-landingBasin-enter')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('mine-site-sell')));
      await tester.pump(const Duration(milliseconds: 300));

      expectThemedResultPanel(tester, find.textContaining('Sold'));
      handle.dispose();
    });

    testWidgets('rejection guidance is a themed result panel at $label', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      final repository = CountingMiningSaveRepository();
      await repository.save(MiningSave.initial(nowUtc: _start));
      await pumpShell(
        tester,
        repository: repository,
        viewport: size,
        useViewSafeArea: true,
      );

      await showRejectionFeedback(tester);

      expectThemedResultPanel(tester, find.text('Select an occupied rig bay.'));
      handle.dispose();
    });

    testWidgets('recovery notice is a themed result panel at $label', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      SharedPreferences.setMockInitialValues({
        MiningSaveRepository.saveKey: '{ malformed mining json',
      });
      final repository = CountingMiningSaveRepository();

      await pumpShell(
        tester,
        repository: repository,
        viewport: size,
        useViewSafeArea: true,
        pumpCycles: 12,
      );

      expectThemedResultPanel(
        tester,
        find.text(
          'Mining progress could not be loaded, so a fresh mining save was '
          'started.',
        ),
      );
      handle.dispose();
    });
  }

  group('non-blocking result feedback', () {
    testWidgets(
      'the first tap opens the Star map while spawn feedback is visible '
      'at 390x844',
      (tester) async {
        // HPA-1086: the old floating SnackBar covered part of the bottom
        // nav, so tapping the lower half of the Star map destination
        // while feedback was visible swallowed the tap. The panel must pass
        // every tap through to the nav.
        final repository = CountingMiningSaveRepository();
        await repository.save(MiningSave.initial(nowUtc: _start));
        await pumpShell(
          tester,
          repository: repository,
          viewport: const Size(390, 844),
          useViewSafeArea: true,
        );

        await tester.tap(find.byKey(const Key('site-card-landingBasin-enter')));
        await tester.pump();
        await tester.tap(find.byKey(const Key('fleet-dock-spawn')));
        // Let the spawn feedback appear before exercising the nav.
        await tester.pumpAndSettle();

        expect(find.text('T1 rig spawned.'), findsOneWidget);
        await tapNavPortion(
          tester,
          find.byKey(const Key('mining-nav-starMap')),
          upper: false,
        );
        await tester.pump();

        expect(find.byKey(const Key('star-map-screen')), findsOneWidget);
        expect(find.byKey(const Key('site-deck-scroll')), findsNothing);
      },
    );

    testWidgets('Mine Site Back receives its first tap under feedback', (
      tester,
    ) async {
      final repository = CountingMiningSaveRepository();
      await repository.save(MiningSave.initial(nowUtc: _start));
      await pumpShell(
        tester,
        repository: repository,
        viewport: const Size(390, 844),
        useViewSafeArea: true,
      );

      await showRejectionFeedback(tester);
      expect(_resultPanel, findsOneWidget);

      // The message starts below Back instead of covering it, and stays
      // pass-through like every other result panel.
      expectPanelClearOf(tester, find.byKey(const Key('mine-site-back')));
      final ignorePointer = tester.widget<IgnorePointer>(
        find
            .ancestor(of: _resultPanel, matching: find.byType(IgnorePointer))
            .first,
      );
      expect(ignorePointer.ignoring, isTrue);
      await tester.tap(find.byKey(const Key('mine-site-back')));
      await tester.pump();

      expect(find.byKey(const Key('site-deck-scroll')), findsOneWidget);
      expect(find.byKey(const Key('mine-site-screen')), findsNothing);
    });

    for (final size in _feedbackViewports) {
      final label = '${size.width.toInt()}x${size.height.toInt()}';

      for (final destination in MiningNavigationDestination.values) {
        testWidgets(
          'feedback keeps ${destination.name} first taps working at $label',
          (tester) async {
            final repository = CountingMiningSaveRepository();
            await repository.save(deployedLandingState(_start, cargo: 10));
            await pumpShell(
              tester,
              repository: repository,
              viewport: size,
              useViewSafeArea: true,
            );

            await showSaleFeedback(tester);
            expect(_resultPanel, findsOneWidget);

            final navButton = find.byKey(Key('mining-nav-${destination.name}'));
            await tapNavPortion(tester, navButton, upper: true);
            await pumpSheet(tester);
            expectDestinationReached(tester, destination);

            if (destination == MiningNavigationDestination.technology ||
                destination == MiningNavigationDestination.stockpile ||
                destination == MiningNavigationDestination.settings) {
              await tester.tap(
                find.bySemanticsLabel(switch (destination) {
                  MiningNavigationDestination.technology => 'Close Technology',
                  MiningNavigationDestination.stockpile => 'Close Stockpile',
                  _ => 'Close Settings',
                }),
              );
              await pumpSheet(tester);

              // Reopening the closed sheet through the nav's lower quarter
              // proves the tap reached the destination. Primary surfaces
              // cover their lower halves in the fresh-shell cases below.
              await tapNavPortion(tester, navButton, upper: false);
              await pumpSheet(tester);
              expectDestinationReached(tester, destination);
            }
          },
        );
      }
    }

    // A lower-quarter re-tap on an already-shown primary surface cannot
    // prove pass-through, so each fresh shell starts on Mine Site with the
    // sale panel up and taps only the lower half of the nav destination.
    for (final size in const [Size(360, 640), Size(874, 402)]) {
      final label = '${size.width.toInt()}x${size.height.toInt()}';
      for (final destination in const [
        MiningNavigationDestination.siteDeck,
        MiningNavigationDestination.starMap,
      ]) {
        testWidgets(
          'feedback keeps the ${destination.name} lower-half first tap '
          'working at $label',
          (tester) async {
            final repository = CountingMiningSaveRepository();
            await repository.save(deployedLandingState(_start, cargo: 10));
            await pumpShell(
              tester,
              repository: repository,
              viewport: size,
              useViewSafeArea: true,
            );

            await showSaleFeedback(tester);
            expect(_resultPanel, findsOneWidget);

            await tapNavPortion(
              tester,
              find.byKey(Key('mining-nav-${destination.name}')),
              upper: false,
            );
            await pumpSheet(tester);

            expectDestinationReached(tester, destination);
            expect(find.byKey(const Key('mine-site-screen')), findsNothing);
          },
        );
      }
    }

    testWidgets('feedback clears portrait Site Deck chrome', (tester) async {
      final repository = CountingMiningSaveRepository();
      await repository.save(deployedLandingState(_start, cargo: 10));
      await pumpShell(
        tester,
        repository: repository,
        viewport: const Size(390, 844),
        useViewSafeArea: true,
      );

      await tester.tap(find.byKey(const Key('site-deck-sell')));
      await tester.pump(const Duration(milliseconds: 300));
      expect(_resultPanel, findsOneWidget);

      for (final key in const [
        'mining-cash-chip',
        'mining-cargo-gauge',
        'site-deck-sell',
        'site-deck-next-goal',
        'mining-bottom-navigation',
      ]) {
        expectPanelClearOf(tester, find.byKey(Key(key)));
      }
    });

    testWidgets('feedback clears portrait Site Deck chrome at 360x640', (
      tester,
    ) async {
      // The narrowest specified portrait viewport: the panel is widest
      // relative to the screen and wraps tallest, while Site Deck Sell ends
      // only 4px above the panel's +160 top.
      final repository = CountingMiningSaveRepository();
      await repository.save(deployedLandingState(_start, cargo: 10));
      await pumpShell(
        tester,
        repository: repository,
        viewport: const Size(360, 640),
        useViewSafeArea: true,
      );

      await tester.tap(find.byKey(const Key('site-deck-sell')));
      await tester.pump(const Duration(milliseconds: 300));
      expect(_resultPanel, findsOneWidget);

      for (final key in const [
        'mining-cash-chip',
        'mining-cargo-gauge',
        'site-deck-sell',
        'site-deck-next-goal',
        'mining-bottom-navigation',
      ]) {
        expectPanelClearOf(tester, find.byKey(Key(key)));
      }
    });

    testWidgets('feedback clears portrait Mine Site chrome', (tester) async {
      final repository = CountingMiningSaveRepository();
      await repository.save(MiningSave.initial(nowUtc: _start));
      await pumpShell(
        tester,
        repository: repository,
        viewport: const Size(390, 844),
        useViewSafeArea: true,
      );

      await showRejectionFeedback(tester);
      expect(_resultPanel, findsOneWidget);

      for (final key in const [
        'mining-cash-chip',
        'mine-site-cargo',
        'fleet-dock',
        'mine-site-sell',
        'mining-bottom-navigation',
      ]) {
        expectPanelClearOf(tester, find.byKey(Key(key)));
      }
    });

    for (final size in const [Size(360, 640), Size(874, 402)]) {
      testWidgets('feedback stays below the idle hint at ${size.width.toInt()}x'
          '${size.height.toInt()}', (tester) async {
        final content = MiningContentRegistry.stellarMining(
          maxMineHp: {
            MiningSiteId.landingBasin: {landingRigDepositIndex: 1e9},
          },
        );
        final repository = CountingMiningSaveRepository(content: content);
        await repository.save(
          dryRefillingLandingState(
            _start,
            content: content,
            refillIn: const Duration(hours: 1),
            cargo: 10,
          ),
        );
        await pumpShell(
          tester,
          content: content,
          repository: repository,
          viewport: size,
          useViewSafeArea: true,
        );
        expect(
          shellHandles(tester).controller.recoveredFromInvalidSave,
          isFalse,
        );

        final enter = find.byKey(const Key('site-card-landingBasin-enter'));
        await tester.ensureVisible(enter);
        await tester.pump();
        await tester.tap(enter);
        await tester.pump();

        final hint = find.byKey(const Key('mine-site-idle-hint'));
        expect(hint, findsOneWidget);
        await tester.tap(find.byKey(const Key('mine-site-sell')));
        await tester.pump(const Duration(milliseconds: 300));
        expect(_resultPanel, findsOneWidget);
        final panelRect = tester.getRect(_resultPanel);
        expect(panelRect.width, greaterThan(0));
        expect(panelRect.height, greaterThan(0));

        expectPanelClearOf(tester, hint);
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
          expectPanelClearOf(tester, find.byKey(Key(key)));
        }
      });
    }

    for (final size in const [Size(360, 640), Size(390, 844), Size(874, 402)]) {
      testWidgets('feedback keeps Back and the top band heading visible at '
          '${size.width.toInt()}x${size.height.toInt()}', (tester) async {
        final repository = CountingMiningSaveRepository();
        await repository.save(MiningSave.initial(nowUtc: _start));
        await pumpShell(
          tester,
          repository: repository,
          viewport: size,
          useViewSafeArea: true,
        );
        await showRejectionFeedback(tester);
        expect(_resultPanel, findsOneWidget);

        // Both the opening framing and a map scrolled to its first heading.
        final scrollable = tester.state<ScrollableState>(
          find.descendant(
            of: find.byKey(const Key('mining-grid-scroll')),
            matching: find.byType(Scrollable),
          ),
        );
        for (final toTop in const [false, true]) {
          if (toTop) {
            scrollable.position.jumpTo(0);
            await tester.pump();
          }
          final panel = tester.getRect(_resultPanel);
          // Controller ruling: the pass-through panel keeps its fixed
          // resting placement ("other messages keep their fixed
          // placement"), so the test pins the placement exactly. The
          // opening max-scroll frame (the deepest-band clamp) parks exactly
          // one band heading inside the fixed resting strip below Back:
          // 360x640 pockets 217–247 inside panel 202–258, 390x844 seams
          // 248.5–281 inside the same strip. Every other visible heading
          // must clear at every frame, the pinned heading itself must
          // clear again at scroll-top, and pockets must clear at the
          // 390x844 opening where seams is the pinned band. Production
          // drift in panel size, resting place, framing or which band the
          // 12-column row scaling parks in the strip all fail these pins.
          final MiningBand? pinnedBand;
          if (size.height > size.width && !toTop) {
            pinnedBand = switch (size) {
              const Size(360, 640) => MiningBand.pockets,
              const Size(390, 844) => MiningBand.seams,
              _ => throw ArgumentError(
                'no pinned opening-frame band measured for portrait $size',
              ),
            };
          } else {
            pinnedBand = null;
          }
          MiningBand? coveredBand;
          var strayCovered = 0;
          Rect? topHeading;
          for (final band in MiningBand.values) {
            final label = find.byKey(Key('mining-band-label-${band.name}'));
            final rect = tester.getRect(label);
            if (!rect.overlaps(Offset.zero & size)) continue;
            // Bands iterate bottom-to-top on screen; the test's headline
            // heading is the one nearest the screen top.
            if (topHeading == null || rect.top < topHeading.top) {
              topHeading = rect;
            }
            if (rect.overlaps(panel)) {
              if (band == pinnedBand) {
                coveredBand = band;
              } else {
                strayCovered++;
              }
              continue;
            }
            expectPanelClearOf(tester, label);
          }
          if (pinnedBand == null) {
            // Scrolled-to-top in portrait and both landscape frames put
            // every visible heading clear of the strip.
            expect(
              strayCovered,
              0,
              reason:
                  'a heading hides under the panel without being the '
                  'pinned opening band',
            );
            expect(coveredBand, isNull);
          } else {
            expect(
              strayCovered,
              0,
              reason:
                  'the opening clamp may hide only the one pinned heading '
                  'inside the fixed resting strip',
            );
            expect(
              coveredBand,
              pinnedBand,
              reason:
                  'exactly the pinned band must sit in the resting '
                  'strip at the opening frame',
            );
          }
          if (!toTop) {
            expect(
              scrollable.position.pixels,
              closeTo(scrollable.position.maxScrollExtent, .5),
              reason: 'the opening framing sits at the max-scroll clamp',
            );
          }
          if (size == const Size(390, 844) && !toTop) {
            expectPanelClearOf(
              tester,
              find.byKey(const Key('mining-band-label-pockets')),
            );
          }
          // The test's headline contract: Back and the top band heading
          // stay readable at every frame.
          if (topHeading != null) {
            expect(
              panel.left < topHeading.right &&
                  panel.right > topHeading.left &&
                  panel.top < topHeading.bottom &&
                  panel.bottom > topHeading.top,
              isFalse,
              reason:
                  'result panel $panel covers the top band heading '
                  '$topHeading',
            );
          }
          if (size.height > size.width) {
            expectPanelClearOf(tester, find.byKey(const Key('mine-site-back')));
          }
          expectPanelClearOf(
            tester,
            find.byKey(const Key('mining-depth-rail')),
          );
          // Still under the HUD, as HPA-1086 placed it.
          expect(
            panel.top,
            greaterThanOrEqualTo(
              tester.getRect(find.byKey(const Key('mine-site-cargo'))).bottom,
            ),
          );
        }
      });
    }

    testWidgets('feedback clears Star map chrome', (tester) async {
      final repository = CountingMiningSaveRepository();
      await repository.save(MiningSave.initial(nowUtc: _start));
      await pumpShell(
        tester,
        repository: repository,
        viewport: const Size(390, 844),
        useViewSafeArea: true,
      );

      await showRejectionFeedback(tester);
      await tapNavPortion(
        tester,
        find.byKey(const Key('mining-nav-starMap')),
        upper: true,
      );
      await tester.pump();
      expect(find.byKey(const Key('star-map-screen')), findsOneWidget);
      expect(_resultPanel, findsOneWidget);

      for (final key in const [
        'mining-cash-chip',
        'mining-cargo-gauge',
        'mining-bottom-navigation',
      ]) {
        expectPanelClearOf(tester, find.byKey(Key(key)));
      }
    });

    testWidgets(
      'feedback clears landscape Site Deck chrome with safe-area insets',
      (tester) async {
        final repository = CountingMiningSaveRepository();
        await repository.save(deployedLandingState(_start, cargo: 10));
        await pumpShell(
          tester,
          repository: repository,
          viewport: const Size(874, 402),
          safeArea: const EdgeInsets.only(left: 44, right: 44),
          useViewSafeArea: true,
        );

        await tester.tap(find.byKey(const Key('site-deck-sell')));
        await tester.pump(const Duration(milliseconds: 300));
        expect(_resultPanel, findsOneWidget);

        for (final key in const [
          'mining-cash-chip',
          'mining-cargo-gauge',
          'site-deck-sell',
          'site-deck-next-goal',
          'mining-bottom-navigation',
        ]) {
          expectPanelClearOf(tester, find.byKey(Key(key)));
        }
      },
    );

    testWidgets(
      'feedback clears landscape Mine Site chrome with safe-area insets',
      (tester) async {
        final repository = CountingMiningSaveRepository();
        await repository.save(deployedLandingState(_start, cargo: 10));
        await pumpShell(
          tester,
          repository: repository,
          viewport: const Size(874, 402),
          safeArea: const EdgeInsets.only(left: 44, right: 44),
          useViewSafeArea: true,
        );

        await showSaleFeedback(tester);
        expect(_resultPanel, findsOneWidget);

        for (final key in const [
          'mining-cash-chip',
          'mine-site-cargo',
          'mine-site-right-rail',
          'mine-site-sell',
          'mining-bottom-navigation',
        ]) {
          expectPanelClearOf(tester, find.byKey(Key(key)));
        }
      },
    );

    testWidgets('feedback expires after four seconds', (tester) async {
      final repository = CountingMiningSaveRepository();
      await repository.save(MiningSave.initial(nowUtc: _start));
      await pumpShell(
        tester,
        repository: repository,
        viewport: const Size(390, 844),
        useViewSafeArea: true,
      );

      await showRejectionFeedback(tester, settle: Duration.zero);
      expect(_resultPanel, findsOneWidget);

      // Still visible immediately before the four-second deadline...
      await tester.pump(const Duration(seconds: 3, milliseconds: 999));
      expect(_resultPanel, findsOneWidget);
      expect(find.text('Select an occupied rig bay.'), findsOneWidget);

      // ... and gone once four seconds have elapsed.
      await tester.pump(const Duration(milliseconds: 10));
      expect(_resultPanel, findsNothing);
      expect(find.text('Select an occupied rig bay.'), findsNothing);
    });

    testWidgets('a new message replaces the visible one without queueing', (
      tester,
    ) async {
      final repository = CountingMiningSaveRepository();
      await repository.save(deployedLandingState(_start, cargo: 10));
      await pumpShell(
        tester,
        repository: repository,
        viewport: const Size(390, 844),
        useViewSafeArea: true,
      );

      // The rejection shows, then ages half of its own four-second window.
      await showRejectionFeedback(tester, settle: Duration.zero);
      await tester.pump(const Duration(seconds: 2));

      // Selling replaces it immediately: the very next frame shows the new
      // message, with no queue or restart delay.
      await tester.tap(find.byKey(const Key('mine-site-sell')));
      await tester.pump();
      expect(_resultPanel, findsOneWidget);
      expect(find.text('Select an occupied rig bay.'), findsNothing);
      expect(find.textContaining('Sold'), findsOneWidget);

      // The replacement survives past the original deadline (two seconds
      // shown plus two remaining) because its own clock restarted...
      await tester.pump(const Duration(seconds: 2, milliseconds: 100));
      expect(_resultPanel, findsOneWidget);
      expect(find.textContaining('Sold'), findsOneWidget);

      // ... stays up immediately before its own four-second deadline...
      await tester.pump(const Duration(seconds: 1, milliseconds: 899));
      expect(_resultPanel, findsOneWidget);

      // ... and expires at its own deadline.
      await tester.pump(const Duration(milliseconds: 10));
      expect(_resultPanel, findsNothing);
      expect(find.textContaining('Sold'), findsNothing);
    });

    testWidgets('the live region follows message changes', (tester) async {
      final handle = tester.ensureSemantics();
      final repository = CountingMiningSaveRepository();
      await repository.save(deployedLandingState(_start, cargo: 10));
      await pumpShell(
        tester,
        repository: repository,
        viewport: const Size(390, 844),
        useViewSafeArea: true,
      );

      const rejection = 'Select an occupied rig bay.';
      await showRejectionFeedback(tester, settle: Duration.zero);
      expect(
        tester.getSemantics(find.text(rejection)).getSemanticsData(),
        isA<SemanticsData>()
            .having((d) => d.label, 'label', rejection)
            .having(
              (d) => d.flagsCollection.isLiveRegion,
              'liveRegion',
              isTrue,
            ),
      );

      // Re-showing the identical message replaces the same live-region node
      // rather than stacking a second announcement source.
      final emptyBay = find.ancestor(
        of: find.byKey(const ValueKey<String>('b3')),
        matching: find.byType(InkWell),
      );
      await tester.tap(emptyBay);
      await tester.pump();
      expect(find.bySemanticsLabel(rejection), findsOneWidget);

      // A different message changes the live-region node's label — the
      // node change live-region announcement responds to — so the replacement
      // is announced instead of the stale text.
      await tester.tap(find.byKey(const Key('mine-site-sell')));
      await tester.pump();
      final saleData = tester
          .getSemantics(find.textContaining('Sold'))
          .getSemanticsData();
      expect(saleData.label, contains('Sold'));
      expect(saleData.flagsCollection.isLiveRegion, isTrue);
      handle.dispose();
    });

    testWidgets('rotation while feedback is visible keeps clearance', (
      tester,
    ) async {
      final repository = CountingMiningSaveRepository();
      await repository.save(MiningSave.initial(nowUtc: _start));
      await pumpShell(
        tester,
        repository: repository,
        viewport: const Size(390, 844),
        useViewSafeArea: true,
      );

      await showRejectionFeedback(tester);
      expect(_resultPanel, findsOneWidget);

      tester.view.physicalSize = const Size(874, 402);
      await tester.pump();

      expect(find.byKey(const Key('mine-site-screen')), findsOneWidget);
      expect(find.text('Select an occupied rig bay.'), findsOneWidget);
      expect(_resultPanel, findsOneWidget);
      for (final key in const [
        'mining-cash-chip',
        'mine-site-cargo',
        'mine-site-right-rail',
        'mining-bottom-navigation',
      ]) {
        expectPanelClearOf(tester, find.byKey(Key(key)));
      }
    });

    testWidgets('feedback appears settled with no entrance animation', (
      tester,
    ) async {
      final repository = CountingMiningSaveRepository();
      await repository.save(MiningSave.initial(nowUtc: _start));
      await pumpShell(
        tester,
        repository: repository,
        viewport: const Size(390, 844),
        useViewSafeArea: true,
      );

      final handle = tester.ensureSemantics();
      await showRejectionFeedback(tester, settle: Duration.zero);

      // First rendered frame: the panel is already at its settled geometry
      // and fully opaque — an entrance animation of any length would show a
      // mid-flight frame here instead.
      expectThemedResultPanel(tester, find.text('Select an occupied rig bay.'));
      expectPanelFullyVisible(tester);
      final settled = tester.getRect(_resultPanel);

      // Short subsequent intervals keep the exact settled geometry and full
      // visibility, so no fade in either direction can be running.
      await tester.pump(const Duration(milliseconds: 16));
      expect(tester.getRect(_resultPanel), settled);
      expectPanelFullyVisible(tester);
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.getRect(_resultPanel), settled);
      expectPanelFullyVisible(tester);
      handle.dispose();
    });

    testWidgets('the feedback timer is canceled on shell disposal', (
      tester,
    ) async {
      final repository = CountingMiningSaveRepository();
      await repository.save(MiningSave.initial(nowUtc: _start));
      await pumpShell(
        tester,
        repository: repository,
        viewport: const Size(390, 844),
        useViewSafeArea: true,
      );

      await showRejectionFeedback(tester);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 5));

      // The expiry callback throws if it ever fires after disposal, so an
      // uncanceled timer surfaces here instead of passing silently.
      expect(tester.takeException(), isNull);
      expect(_resultPanel, findsNothing);
    });

    testWidgets('a repeated message re-keys its live region', (tester) async {
      final repository = CountingMiningSaveRepository();
      await repository.save(MiningSave.initial(nowUtc: _start));
      await pumpShell(
        tester,
        repository: repository,
        viewport: const Size(390, 844),
        useViewSafeArea: true,
      );

      await tester.tap(find.byKey(const Key('site-card-landingBasin-enter')));
      await tester.pump();
      final emptyBay = find.ancestor(
        of: find.byKey(const ValueKey<String>('b3')),
        matching: find.byType(InkWell),
      );
      await tester.tap(emptyBay);
      await tester.pump(const Duration(milliseconds: 300));
      final firstKey = tester
          .widget<Semantics>(
            find.descendant(of: _resultPanel, matching: find.byType(Semantics)),
          )
          .key;

      await tester.tap(emptyBay);
      await tester.pump(const Duration(milliseconds: 300));
      final secondKey = tester
          .widget<Semantics>(
            find.descendant(of: _resultPanel, matching: find.byType(Semantics)),
          )
          .key;

      // Same text, new live-region identity, so screen readers announce it.
      expect(secondKey, isNot(firstKey));
      expect(find.text('Select an occupied rig bay.'), findsOneWidget);
    });
  });

  testWidgets('Site Deck surveys, builds, then enters a site', (tester) async {
    final initial = MiningSave.initial(nowUtc: _start);
    final repository = CountingMiningSaveRepository();
    await repository.save(
      initial.copyWith(
        cash: 300,
        sites: {
          ...initial.sites,
          MiningSiteId.landingBasin: initial.sites[MiningSiteId.landingBasin]!
              .copyWith(stage: MiningSiteStage.built),
        },
      ),
    );
    await pumpShell(tester, repository: repository);

    await tester.ensureVisible(
      find.byKey(const Key('site-card-carbonRidge-survey')),
    );
    await tester.drag(
      find.byKey(const Key('site-deck-scroll')),
      const Offset(0, -240),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('site-card-carbonRidge-survey')));
    await tester.pump(const Duration(milliseconds: 300));

    final controller = shellHandles(tester).controller;
    expect(
      controller.state.sites[MiningSiteId.carbonRidge]!.stage,
      MiningSiteStage.surveyed,
    );
    expect(controller.state.sites[MiningSiteId.carbonRidge]!.isBuilt, isFalse);
    expect(controller.state.cash, 260);

    // An intentional follow-up waits out the post-survey double-tap guard.
    await tester.pump(const Duration(milliseconds: 301));
    await tester.tap(find.byKey(const Key('site-card-carbonRidge-build')));
    await tester.pump(const Duration(milliseconds: 300));

    expect(
      controller.state.sites[MiningSiteId.carbonRidge]!.stage,
      MiningSiteStage.built,
    );
    expect(controller.state.sites[MiningSiteId.carbonRidge]!.isBuilt, isTrue);
    expect(controller.state.cash, 50);

    final enter = find.byKey(const Key('site-card-carbonRidge-enter'));
    await tester.ensureVisible(enter);
    await tester.pump();
    await tester.tap(enter);
    await tester.pump();
    expect(find.byType(MineSiteScreen), findsOneWidget);
    expect(
      tester.widget<MineSiteScreen>(find.byType(MineSiteScreen)).view.siteId,
      MiningSiteId.carbonRidge,
    );
  });

  testWidgets(
    'recovered save attempts initial persistence and explains reset',
    (tester) async {
      SharedPreferences.setMockInitialValues({
        MiningSaveRepository.saveKey: '{ malformed mining json',
      });
      final repository = CountingMiningSaveRepository();

      await pumpShell(tester, repository: repository, pumpCycles: 12);

      expect(repository.saveCount, 1);
      expect(
        find.text(
          'Mining progress could not be loaded, so a fresh mining save was '
          'started.',
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('timer refresh accrues cargo without persisting', (tester) async {
    final clock = TestClock(_start);
    final repository = CountingMiningSaveRepository();
    await repository.save(deployedLandingBasin(_start));
    final savesBeforeTicks = repository.saveCount;

    await pumpShell(tester, repository: repository, clock: clock);
    clock.now = _start.add(const Duration(seconds: 2));
    await tester.pump(const Duration(seconds: 2));

    final gauge = tester.widget<MiningCargoGauge>(
      find.byKey(const Key('mining-cargo-gauge')),
    );
    expect(gauge.cargo, .25);
    expect(gauge.projectedValue, 1);
    expect(repository.saveCount, savesBeforeTicks);
    expect(
      shellHandles(
        tester,
      ).controller.state.sites[MiningSiteId.landingBasin]!.storedAmount,
      .25,
    );
  });

  testWidgets('passive Landing Basin production increments one impact', (
    tester,
  ) async {
    final clock = TestClock(_start);
    final repository = CountingMiningSaveRepository();
    await repository.save(deployedLandingBasin(clock.now));
    final savesBeforeTick = repository.saveCount;

    await pumpShell(tester, repository: repository, clock: clock);
    await tester.tap(find.byKey(const Key('site-card-landingBasin-enter')));
    await tester.pump();

    final before = tester
        .widget<MineSiteScreen>(find.byType(MineSiteScreen))
        .impactSequence;

    await pumpMiningTick(tester, clock);

    final after = tester
        .widget<MineSiteScreen>(find.byType(MineSiteScreen))
        .impactSequence;
    final gauge = tester.widget<MiningCargoGauge>(
      find.byKey(const Key('mining-cargo-gauge')),
    );

    expect(after - before, 1);
    expect(gauge.cargo, closeTo(.125, .0001));
    expect(repository.saveCount, savesBeforeTick);
  });

  testWidgets('delayed foreground accrual still emits one impact', (
    tester,
  ) async {
    final clock = TestClock(_start);
    final repository = CountingMiningSaveRepository();
    await repository.save(deployedLandingBasin(clock.now));
    await pumpShell(tester, repository: repository, clock: clock);
    await tester.tap(find.byKey(const Key('site-card-landingBasin-enter')));
    await tester.pump();

    final before = tester
        .widget<MineSiteScreen>(find.byType(MineSiteScreen))
        .impactSequence;

    await pumpMiningTick(tester, clock, elapsed: const Duration(seconds: 3));

    final after = tester
        .widget<MineSiteScreen>(find.byType(MineSiteScreen))
        .impactSequence;
    expect(after - before, 1);
    expect(
      shellHandles(
        tester,
      ).controller.state.sites[MiningSiteId.landingBasin]!.storedAmount,
      closeTo(0.375, .0001),
    );
  });

  testWidgets('final-fill production emits one impact and stops at capacity', (
    tester,
  ) async {
    final clock = TestClock(_start);
    final repository = CountingMiningSaveRepository();
    final fullBase = deployedLandingState(clock.now, cargo: 899.875);
    await repository.save(
      fullBase.copyWith(
        sites: {
          ...fullBase.sites,
          MiningSiteId.landingBasin: fullBase.sites[MiningSiteId.landingBasin]!
              .copyWith(commissioned: false),
        },
      ),
    );
    final effects = FakeBackgroundMusicPlayer();
    final audio = AudioManager(
      backgroundMusicPlayer: FakeBackgroundMusicPlayer(),
      soundEffectPlayer: effects,
    );
    addTearDown(audio.dispose);
    await pumpShell(
      tester,
      repository: repository,
      clock: clock,
      audioManager: audio,
    );
    await tester.tap(find.byKey(const Key('site-card-landingBasin-enter')));
    await tester.pump();

    final before = tester
        .widget<MineSiteScreen>(find.byType(MineSiteScreen))
        .impactSequence;

    await pumpMiningTick(tester, clock);

    final after = tester
        .widget<MineSiteScreen>(find.byType(MineSiteScreen))
        .impactSequence;
    expect(after - before, 1);
    expect(
      shellHandles(
        tester,
      ).controller.state.sites[MiningSiteId.landingBasin]!.storedAmount,
      900,
    );

    await pumpMiningTick(tester, clock);

    final afterFull = tester
        .widget<MineSiteScreen>(find.byType(MineSiteScreen))
        .impactSequence;
    expect(afterFull - after, 0);
    expect(
      effects.playedAssets.where((path) => path == 'audio/cargoFull.wav'),
      hasLength(1),
    );
  });

  testWidgets('closed Landing Basin production emits no impact', (
    tester,
  ) async {
    final clock = TestClock(_start);
    final initial = deployedLandingBasin(clock.now);
    final repository = CountingMiningSaveRepository();
    await repository.save(
      initial.copyWith(
        sites: {
          ...initial.sites,
          MiningSiteId.carbonRidge: initial.sites[MiningSiteId.carbonRidge]!
              .copyWith(
                stage: MiningSiteStage.built,
                commissioned: true,
                mines: openMotherlodeHistory(_historySite),
              ),
        },
      ),
    );
    await pumpShell(tester, repository: repository, clock: clock);
    final carbonRidge = find.byKey(const Key('site-card-carbonRidge-enter'));
    await tester.ensureVisible(carbonRidge);
    await tester.tap(carbonRidge);
    await tester.pump();

    final before = tester
        .widget<MineSiteScreen>(find.byType(MineSiteScreen))
        .impactSequence;
    await pumpMiningTick(tester, clock);
    final after = tester
        .widget<MineSiteScreen>(find.byType(MineSiteScreen))
        .impactSequence;

    expect(after - before, 0);
  });

  testWidgets('Landing Basin without a rig emits no impact', (tester) async {
    final clock = TestClock(_start);
    final initial = MiningSave.initial(nowUtc: clock.now);
    final repository = CountingMiningSaveRepository();
    await repository.save(
      initial.copyWith(
        sites: {
          ...initial.sites,
          MiningSiteId.landingBasin: initial.sites[MiningSiteId.landingBasin]!
              .copyWith(
                commissioned: true,
                mines: openMotherlodeHistory(_historySite),
              ),
        },
      ),
    );
    await pumpShell(tester, repository: repository, clock: clock);
    await tester.tap(find.byKey(const Key('site-card-landingBasin-enter')));
    await tester.pump();

    final before = tester
        .widget<MineSiteScreen>(find.byType(MineSiteScreen))
        .impactSequence;
    await pumpMiningTick(tester, clock);
    final after = tester
        .widget<MineSiteScreen>(find.byType(MineSiteScreen))
        .impactSequence;

    expect(after - before, 0);
  });

  testWidgets('already-full Landing Basin production emits no impact', (
    tester,
  ) async {
    final clock = TestClock(_start);
    final repository = CountingMiningSaveRepository();
    await repository.save(deployedLandingState(clock.now, cargo: 900));
    final effects = FakeBackgroundMusicPlayer();
    final audio = AudioManager(
      backgroundMusicPlayer: FakeBackgroundMusicPlayer(),
      soundEffectPlayer: effects,
    );
    addTearDown(audio.dispose);
    await pumpShell(
      tester,
      repository: repository,
      clock: clock,
      audioManager: audio,
    );
    await tester.tap(find.byKey(const Key('site-card-landingBasin-enter')));
    await tester.pump();

    final before = tester
        .widget<MineSiteScreen>(find.byType(MineSiteScreen))
        .impactSequence;
    await pumpMiningTick(tester, clock);
    final after = tester
        .widget<MineSiteScreen>(find.byType(MineSiteScreen))
        .impactSequence;

    expect(after - before, 0);
    expect(
      effects.playedAssets.where((path) => path == 'audio/cargoFull.wav'),
      isEmpty,
    );
  });

  testWidgets('controller and audio identities survive rebuild and rotation', (
    tester,
  ) async {
    final clock = TestClock(_start);
    final repository = CountingMiningSaveRepository();
    final player = FakeBackgroundMusicPlayer();
    final audioManager = AudioManager(
      backgroundMusicPlayer: player,
      soundEffectPlayer: FakeBackgroundMusicPlayer(),
    );
    const shellKey = ValueKey('stable-mining-shell');

    await pumpShell(
      tester,
      repository: repository,
      clock: clock,
      audioManager: audioManager,
      shellKey: shellKey,
    );
    final before = shellHandles(tester);

    final portraitSize = tester.view.physicalSize;
    try {
      tester.view.physicalSize = const Size(640, 360);
      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(),
            child: MiningShell(
              key: shellKey,
              content: MiningContentRegistry.stellarMining(),
              repository: repository,
              nowUtc: clock.call,
              audioManager: audioManager,
            ),
          ),
        ),
      );
      await tester.pump();

      final after = shellHandles(tester);
      expect(after.controller, same(before.controller));
      expect(after.audioManager, same(before.audioManager));
    } finally {
      tester.view.physicalSize = portraitSize;
      await tester.pump();
    }
  });

  testWidgets('first gesture starts BGM through the injected manager', (
    tester,
  ) async {
    final player = FakeBackgroundMusicPlayer();
    final audioManager = AudioManager(
      backgroundMusicPlayer: player,
      soundEffectPlayer: FakeBackgroundMusicPlayer(),
    );
    await pumpShell(tester, audioManager: audioManager);

    await tester.tap(find.byKey(const Key('site-deck-scroll')));
    await tester.pump();

    expect(player.playedAssets, <String>['audio/orbital_foundry.mp3']);
  });

  testWidgets('audio gestures wait for preferences to finish loading', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({'audio.musicEnabled': false});
    final player = FakeBackgroundMusicPlayer();
    final audioManager = DelayedAudioPrefsManager(
      backgroundMusicPlayer: player,
    );

    await pumpShell(tester, audioManager: audioManager, pumpCycles: 1);
    await audioManager.loadStarted.future;
    await tester.tap(find.byKey(const Key('mining-shell-loading')));
    await tester.pump();
    expect(player.playedAssets, isEmpty);

    audioManager.allowLoad.complete();
    await tester.pump();
    await tester.pump();
    expect(audioManager.musicEnabled, isFalse);
  });

  testWidgets('a failed initial load retries without resetting the save', (
    tester,
  ) async {
    final saved = deployedLandingState(_start, cargo: 12);
    SharedPreferences.setMockInitialValues({
      MiningSaveRepository.saveKey: jsonEncode(saved.toJson()),
    });
    final repository = FlakyLoadMiningSaveRepository();

    await pumpShell(tester, repository: repository);

    expect(find.text('Mining storage is unavailable.'), findsOneWidget);
    expect(find.byKey(const Key('mining-shell-retry')), findsOneWidget);
    expect(find.byKey(const Key('site-deck-scroll')), findsNothing);
    expect(repository.loadCount, 1);

    repository.failLoads = false;
    await tester.tap(find.byKey(const Key('mining-shell-retry')));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(repository.loadCount, 2);
    expect(find.byKey(const Key('site-deck-scroll')), findsOneWidget);
    expect(find.text('Mining storage is unavailable.'), findsNothing);
    final landing = shellHandles(
      tester,
    ).controller.state.sites[MiningSiteId.landingBasin]!;
    expect(landing.storedAmount, 12);
    expect(landing.rigPlacements, hasLength(1));
    expect(tester.takeException(), isNull);
  });

  testWidgets('pre-initialization renders no enabled mining actions', (
    tester,
  ) async {
    final audioManager = DelayedAudioPrefsManager(
      backgroundMusicPlayer: FakeBackgroundMusicPlayer(),
      soundEffectPlayer: FakeBackgroundMusicPlayer(),
    );

    await pumpShell(tester, audioManager: audioManager, pumpCycles: 1);
    await audioManager.loadStarted.future;

    expect(find.byKey(const Key('mining-shell-loading')), findsOneWidget);
    expect(find.byKey(const Key('site-deck-scroll')), findsNothing);
    expect(find.byKey(const Key('fleet-dock-spawn')), findsNothing);
    expect(find.byKey(const Key('mining-bottom-navigation')), findsNothing);
    expect(find.byType(OutlinedButton), findsNothing);

    audioManager.allowLoad.complete();
    await tester.pump();
    await tester.pump();
    expect(find.byKey(const Key('site-deck-scroll')), findsOneWidget);
    expect(shellHandles(tester).controller.state.cash, 100);
  });

  testWidgets('settings keeps the injected AudioManager preferences', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'audio.musicEnabled': false,
      'audio.musicVolume': 0.75,
    });
    final audioManager = AudioManager(
      backgroundMusicPlayer: FakeBackgroundMusicPlayer(),
      soundEffectPlayer: FakeBackgroundMusicPlayer(),
    );
    await pumpShell(tester, audioManager: audioManager);

    shellHandles(tester).openSettings();
    await tester.pump(const Duration(milliseconds: 300));

    final sheet = find.byKey(const Key('mining-settings-sheet'));
    expect(sheet, findsOneWidget);
    expect(
      tester
          .widget<Semantics>(find.byKey(const Key('mining-music-state')))
          .properties
          .toggled,
      isFalse,
    );
    expect(
      tester
          .widget<Slider>(
            find.descendant(of: sheet, matching: find.byType(Slider)),
          )
          .value,
      0.75,
    );
  });

  testWidgets('reduced motion follows MediaQuery at the shell owner', (
    tester,
  ) async {
    await pumpShell(tester, disableAnimations: true);

    expect(shellHandles(tester).reducedMotion, isTrue);
  });

  testWidgets(
    'pause stops the timer, checkpoints, and resume shows Offline Return',
    (tester) async {
      final clock = TestClock(_start);
      final repository = CountingMiningSaveRepository();
      await repository.save(deployedLandingBasin(_start));
      await pumpShell(tester, repository: repository, clock: clock);

      clock.now = _start.add(const Duration(seconds: 4));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump(const Duration(milliseconds: 500));
      expect(repository.saveCount, 2);
      expect(
        shellHandles(
          tester,
        ).controller.state.sites[MiningSiteId.landingBasin]!.storedAmount,
        .5,
      );

      clock.now = _start.add(const Duration(minutes: 6));
      await tester.pump(const Duration(seconds: 2));
      expect(
        shellHandles(
          tester,
        ).controller.state.sites[MiningSiteId.landingBasin]!.storedAmount,
        .5,
      );

      // A real device reports inactive on its way back to resumed; it must
      // not consume the away window before resume() can summarize it.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byKey(const Key('offline-return-sheet')), findsOneWidget);
      expect(find.textContaining('Gold'), findsWidgets);
    },
  );

  testWidgets('the return sheet lists the sites whose rigs idled while away', (
    tester,
  ) async {
    final clock = TestClock(_start);
    final repository = CountingMiningSaveRepository();
    final site = MiningContentRegistry.stellarMining().site(
      MiningSiteId.landingBasin,
    );
    // One T1 on each of two pockets: both run dry within minutes, and the
    // second distinct exhaustion opens the seams while the player is away.
    final base = MiningSave.initial(nowUtc: _start);
    await repository.save(
      base.copyWith(
        sites: {
          ...base.sites,
          MiningSiteId.landingBasin: base.sites[MiningSiteId.landingBasin]!
              .copyWith(
                rigPlacements: [
                  for (final deposit in site.deposits.take(2))
                    MiningRigPlacement(
                      tier: RigTier.t1,
                      cell: site.perimeterCellsByDeposit[deposit]!.first,
                    ),
                ],
              ),
        },
      ),
    );
    await pumpShell(tester, repository: repository, clock: clock);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump(const Duration(milliseconds: 500));
    clock.now = _start.add(const Duration(hours: 1));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.byKey(const Key('offline-return-sheet')), findsOneWidget);
    final row = find.byKey(const Key('offline-return-needs-landingBasin'));
    expect(row, findsOneWidget);
    expect(
      find.descendant(
        of: row,
        matching: find.text('2 rigs idle · 2 mines dry · seams opened'),
      ),
      findsOneWidget,
    );
    expect(
      tester
          .widget<Text>(find.byKey(const Key('offline-return-next-action')))
          .data,
      'Next: move idle rigs to a working mine, then sell.',
    );
    expect(find.text('1 OF 3 SITES'), findsOneWidget);
  });

  group('a return that produced nothing', () {
    // Both pockets are already dry with a T1 rig each, so every rig sits idle
    // before the player leaves and nothing is produced while away.
    Future<CountingMiningSaveRepository> saveIdleFleet({
      bool dry = true,
    }) async {
      final repository = CountingMiningSaveRepository();
      final site = MiningContentRegistry.stellarMining().site(
        MiningSiteId.landingBasin,
      );
      final base = MiningSave.initial(nowUtc: _start);
      final landing = base.sites[MiningSiteId.landingBasin]!;
      await repository.save(
        base.copyWith(
          sites: {
            ...base.sites,
            MiningSiteId.landingBasin: dry
                ? landing.copyWith(
                    rigPlacements: [
                      for (final deposit in site.deposits.take(2))
                        MiningRigPlacement(
                          tier: RigTier.t1,
                          cell: site.perimeterCellsByDeposit[deposit]!.first,
                        ),
                    ],
                    mines: [
                      for (var index = 0; index < landing.mines.length; index++)
                        index < 2
                            ? MineProgress(
                                remainingHp: 0,
                                refillAtUtc: _start.add(
                                  const Duration(hours: 2),
                                ),
                                everExhausted: true,
                              )
                            : landing.mines[index],
                    ],
                  )
                : landing,
          },
        ),
      );
      return repository;
    }

    Future<void> leaveAndReturn(
      WidgetTester tester, {
      required Duration away,
      bool dry = true,
    }) async {
      final clock = TestClock(_start);
      final repository = await saveIdleFleet(dry: dry);
      await pumpShell(tester, repository: repository, clock: clock);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump(const Duration(milliseconds: 500));
      clock.now = _start.add(away);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(
        shellHandles(
          tester,
        ).controller.state.sites[MiningSiteId.landingBasin]!.storedAmount,
        0,
        reason: 'nothing was produced while away',
      );
    }

    testWidgets('still lists the idle rigs and dry mines that need the player', (
      tester,
    ) async {
      await leaveAndReturn(tester, away: const Duration(minutes: 10));

      expect(find.byKey(const Key('offline-return-sheet')), findsOneWidget);
      final row = find.byKey(const Key('offline-return-needs-landingBasin'));
      expect(
        find.descendant(
          of: row,
          matching: find.text('2 rigs idle · 2 mines dry'),
        ),
        findsOneWidget,
      );
      expect(
        tester
            .widget<Text>(find.byKey(const Key('offline-return-next-action')))
            .data,
        'Next: move idle rigs to a working mine, then sell.',
      );
      // No ore was credited, so nothing claims to be and no resource row shows.
      expect(find.text('Away\n10m'), findsOneWidget);
      expect(find.textContaining('Credited'), findsNothing);
      expect(find.byKey(const Key('offline-resource-gold')), findsNothing);
    });

    testWidgets('stays hidden for an absence under five minutes', (
      tester,
    ) async {
      await leaveAndReturn(tester, away: const Duration(minutes: 4));

      expect(find.byKey(const Key('offline-return-sheet')), findsNothing);
    });

    testWidgets('stays hidden when no site needs the player', (tester) async {
      await leaveAndReturn(
        tester,
        away: const Duration(minutes: 10),
        dry: false,
      );

      expect(find.byKey(const Key('offline-return-sheet')), findsNothing);
    });

    // A cold start has no pause/resume pair: the shell is created after the
    // away interval and reads it from the saved anchor.
    Future<void> coldStart(
      WidgetTester tester, {
      required Duration away,
      bool dry = true,
    }) async {
      final repository = await saveIdleFleet(dry: dry);
      await pumpShell(
        tester,
        repository: repository,
        clock: TestClock(_start.add(away)),
      );
      await tester.pump(const Duration(milliseconds: 300));
      expect(
        shellHandles(
          tester,
        ).controller.state.sites[MiningSiteId.landingBasin]!.storedAmount,
        0,
        reason: 'nothing was produced while away',
      );
    }

    testWidgets('a cold start still lists the idle rigs and dry mines', (
      tester,
    ) async {
      await coldStart(tester, away: const Duration(minutes: 10));

      expect(find.byKey(const Key('offline-return-sheet')), findsOneWidget);
      expect(find.text('Away\n10m'), findsOneWidget);
      expect(find.byKey(const Key('offline-return-needs-you')), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const Key('offline-return-needs-landingBasin')),
          matching: find.text('2 rigs idle · 2 mines dry'),
        ),
        findsOneWidget,
      );
      expect(find.textContaining('Credited'), findsNothing);
    });

    testWidgets('a cold start under five minutes stays hidden', (tester) async {
      await coldStart(tester, away: const Duration(minutes: 3));

      expect(find.byKey(const Key('offline-return-sheet')), findsNothing);
    });

    testWidgets('a healthy cold start that produced nothing stays hidden', (
      tester,
    ) async {
      await coldStart(tester, away: const Duration(minutes: 10), dry: false);

      expect(find.byKey(const Key('offline-return-sheet')), findsNothing);
    });
  });

  testWidgets(
    'inactive then resumed accrues silently with no checkpoint or sheet',
    (tester) async {
      final clock = TestClock(_start);
      final repository = CountingMiningSaveRepository();
      await repository.save(deployedLandingBasin(_start));
      final platform = FakeStorageAlertPlatform();
      await pumpShell(
        tester,
        repository: repository,
        clock: clock,
        storageAlerts: StorageAlerts(platform: platform),
      );

      // A system dialog or the notification shade only inactivates: no
      // checkpoint, no alert projection, and the return sheet stays hidden
      // even though the site kept producing.
      clock.now = _start.add(const Duration(minutes: 6));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(repository.saveCount, 1);
      expect(platform.scheduleCount, 0);
      expect(find.byKey(const Key('offline-return-sheet')), findsNothing);
      expect(
        shellHandles(
          tester,
        ).controller.state.sites[MiningSiteId.landingBasin]!.storedAmount,
        greaterThan(0),
      );
    },
  );

  testWidgets('a resume superseded by inactive restarts the foreground timer', (
    tester,
  ) async {
    final clock = TestClock(_start);
    final repository = CountingMiningSaveRepository();
    await repository.save(deployedLandingState(_start));
    await pumpShell(tester, repository: repository, clock: clock);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    await tester.pump();

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    final accrued = shellHandles(
      tester,
    ).controller.state.sites[MiningSiteId.landingBasin]!.storedAmount;

    clock.now = _start.add(const Duration(seconds: 2));
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));

    expect(
      shellHandles(
        tester,
      ).controller.state.sites[MiningSiteId.landingBasin]!.storedAmount,
      greaterThan(accrued),
    );
  });

  testWidgets(
    'backgrounding during initialization does not start the refresh timer',
    (tester) async {
      final clock = TestClock(_start);
      final repository = CountingMiningSaveRepository();
      await repository.save(deployedLandingState(_start));
      final audio = DelayedAudioPrefsManager(
        backgroundMusicPlayer: FakeBackgroundMusicPlayer(),
        soundEffectPlayer: FakeBackgroundMusicPlayer(),
      );
      addTearDown(audio.dispose);
      final platform = FakeStorageAlertPlatform();
      await pumpShell(
        tester,
        repository: repository,
        clock: clock,
        audioManager: audio,
        storageAlerts: StorageAlerts(platform: platform),
        pumpCycles: 1,
      );
      await audio.loadStarted.future;

      // The pause arrives before the shell is initialized, so it is
      // ignored; initialization then completes while still backgrounded.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      audio.allowLoad.complete();
      await tester.pump();
      await tester.pump();

      clock.now = _start.add(const Duration(seconds: 5));
      await tester.pump(const Duration(seconds: 2));
      expect(
        shellHandles(
          tester,
        ).controller.state.sites[MiningSiteId.landingBasin]!.storedAmount,
        0.0,
      );

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(
        shellHandles(
          tester,
        ).controller.state.sites[MiningSiteId.landingBasin]!.storedAmount,
        greaterThan(0),
      );
    },
  );

  testWidgets('a failing checkpoint save is swallowed and the shell works', (
    tester,
  ) async {
    final clock = TestClock(_start);
    final repository = FailingMiningSaveRepository();
    await repository.save(deployedLandingState(_start));
    await pumpShell(tester, repository: repository, clock: clock);

    repository.failSaves = true;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();

    // The best-effort checkpoint handler absorbs the storage failure: the
    // lifecycle still completes, and resume accrues from the last good save.
    clock.now = _start.add(const Duration(minutes: 6));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const Key('offline-return-sheet')), findsOneWidget);
  });

  testWidgets(
    'a cold load under five minutes accrues without the return sheet',
    (tester) async {
      final clock = TestClock(
        _start.add(const Duration(minutes: 4, seconds: 59)),
      );
      final repository = CountingMiningSaveRepository();
      await repository.save(deployedLandingBasin(_start));
      await pumpShell(tester, repository: repository, clock: clock);

      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.byKey(const Key('offline-return-sheet')), findsNothing);
      expect(
        shellHandles(
          tester,
        ).controller.state.sites[MiningSiteId.landingBasin]!.storedAmount,
        greaterThan(0),
      );

      final accrued = shellHandles(
        tester,
      ).controller.state.sites[MiningSiteId.landingBasin]!.storedAmount;
      expect(repository.saveCount, 1);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(repository.saveCount, 2);

      final persisted = await repository.load(nowUtc: clock.now);
      expect(persisted.recoveredFromInvalidSave, isFalse);
      expect(
        persisted.state.sites[MiningSiteId.landingBasin]!.storedAmount,
        accrued,
      );
      expect(persisted.state.lastAccruedAtUtc, clock.now);

      final reloaded = MiningController(
        content: MiningContentRegistry.stellarMining(),
        repository: repository,
        nowUtc: clock.call,
      );
      await reloaded.initialize();
      expect(
        reloaded.state.sites[MiningSiteId.landingBasin]!.storedAmount,
        accrued,
      );
    },
  );

  testWidgets('a cold load at five minutes shows the return sheet', (
    tester,
  ) async {
    final clock = TestClock(_start.add(const Duration(minutes: 5)));
    final repository = CountingMiningSaveRepository();
    await repository.save(deployedLandingBasin(_start));
    await pumpShell(tester, repository: repository, clock: clock);

    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.byKey(const Key('offline-return-sheet')), findsOneWidget);
    expect(find.textContaining('Gold'), findsWidgets);
  });

  testWidgets(
    'a background return under five minutes accrues without the sheet',
    (tester) async {
      final clock = TestClock(_start);
      final repository = CountingMiningSaveRepository();
      await repository.save(deployedLandingBasin(_start));
      await pumpShell(tester, repository: repository, clock: clock);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      await tester.pump();

      clock.now = _start.add(const Duration(minutes: 4, seconds: 59));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.byKey(const Key('offline-return-sheet')), findsNothing);
      expect(
        shellHandles(
          tester,
        ).controller.state.sites[MiningSiteId.landingBasin]!.storedAmount,
        greaterThan(0),
      );

      final accrued = shellHandles(
        tester,
      ).controller.state.sites[MiningSiteId.landingBasin]!.storedAmount;
      expect(repository.saveCount, 2);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(repository.saveCount, 3);

      final persisted = await repository.load(nowUtc: clock.now);
      expect(persisted.recoveredFromInvalidSave, isFalse);
      expect(
        persisted.state.sites[MiningSiteId.landingBasin]!.storedAmount,
        accrued,
      );
      expect(persisted.state.lastAccruedAtUtc, clock.now);

      final reloaded = MiningController(
        content: MiningContentRegistry.stellarMining(),
        repository: repository,
        nowUtc: clock.call,
      );
      await reloaded.initialize();
      expect(
        reloaded.state.sites[MiningSiteId.landingBasin]!.storedAmount,
        accrued,
      );
    },
  );

  testWidgets('a background return at five minutes shows the sheet', (
    tester,
  ) async {
    final clock = TestClock(_start);
    final repository = CountingMiningSaveRepository();
    await repository.save(deployedLandingBasin(_start));
    await pumpShell(tester, repository: repository, clock: clock);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    await tester.pump();

    clock.now = _start.add(const Duration(minutes: 5));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.byKey(const Key('offline-return-sheet')), findsOneWidget);
    expect(find.textContaining('Gold'), findsWidgets);
  });

  testWidgets(
    'Offline Return SELL ALL dismisses the sheet and sells every unlocked '
    'planet once',
    (tester) async {
      final clock = TestClock(_start.add(const Duration(minutes: 5)));
      final repository = CountingMiningSaveRepository();
      await repository.save(multiProducerState(_start));
      final effects = FakeBackgroundMusicPlayer();
      final audio = AudioManager(
        backgroundMusicPlayer: FakeBackgroundMusicPlayer(),
        soundEffectPlayer: effects,
      );
      addTearDown(audio.dispose);
      await pumpShell(
        tester,
        repository: repository,
        clock: clock,
        audioManager: audio,
      );

      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byKey(const Key('offline-return-sheet')), findsOneWidget);
      expect(find.text('SELL ALL · +4,080'), findsOneWidget);

      await tester.tap(find.byKey(const Key('offline-return-sell-all')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('offline-return-sheet')), findsNothing);
      final state = shellHandles(tester).controller.state;
      expect(state.cash, 4080);
      expect(state.sites[MiningSiteId.landingBasin]!.storedAmount, 0);
      expect(state.sites[MiningSiteId.frozenBasin]!.storedAmount, 0);
      expect(find.text('Sold 4,080 cash.'), findsOneWidget);
      expect(
        effects.playedAssets.where((path) => path == 'audio/sale.wav'),
        hasLength(1),
      );
    },
  );

  testWidgets(
    'Offline Return SELL ALL over an open sheet exposes the shell before '
    'reporting the sale',
    (tester) async {
      final clock = TestClock(_start);
      final repository = CountingMiningSaveRepository();
      await repository.save(deployedLandingState(_start, cargo: 10));
      await pumpShell(tester, repository: repository, clock: clock);

      shellHandles(tester).openTechnology();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byKey(const Key('mining-technology-sheet')), findsOneWidget);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      clock.now = _start.add(const Duration(minutes: 6));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byKey(const Key('offline-return-sheet')), findsOneWidget);
      expect(find.byKey(const Key('mining-technology-sheet')), findsOneWidget);

      await tester.tap(find.byKey(const Key('offline-return-sell-all')));
      await tester.pumpAndSettle();

      // The sale feedback renders on the shell beneath modal routes, so both
      // stacked sheets must be gone for it to be visible.
      expect(find.byKey(const Key('offline-return-sheet')), findsNothing);
      expect(find.byKey(const Key('mining-technology-sheet')), findsNothing);
      expect(find.textContaining('Sold '), findsOneWidget);
    },
  );

  testWidgets(
    'Offline Return SELL ALL during a checkpoint reports busy and sells '
    'nothing',
    (tester) async {
      final clock = TestClock(_start.add(const Duration(minutes: 5)));
      final repository = DelayedMiningSaveRepository();
      await repository.save(deployedLandingState(_start, cargo: 10));
      await pumpShell(tester, repository: repository, clock: clock);

      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byKey(const Key('offline-return-sheet')), findsOneWidget);
      expect(find.text('SELL ALL · +70'), findsOneWidget);

      repository.delayNextSave = true;
      unawaited(shellHandles(tester).controller.checkpoint());
      await repository.saveStarted.future;
      await tester.pump();
      expect(shellHandles(tester).controller.isBusy, isTrue);

      await tester.tap(find.byKey(const Key('offline-return-sell-all')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('offline-return-sheet')), findsNothing);
      expect(
        find.descendant(
          of: _resultPanel,
          matching: find.text('Finishing previous action…'),
        ),
        findsOneWidget,
      );
      expect(find.text('Sold 85 cash.'), findsNothing);

      repository.allowSave.complete();
      await tester.pump(const Duration(milliseconds: 300));

      final state = shellHandles(tester).controller.state;
      expect(state.cash, 100);
      expect(state.sites[MiningSiteId.landingBasin]!.storedAmount, 17.5);
      expect(find.text('Sold 640 cash.'), findsNothing);
      expect(find.text('Sold 70 cash.'), findsNothing);
    },
  );

  testWidgets(
    'rejects a mining strike callback captured before a hide/resume cycle',
    (tester) async {
      final repository = CountingMiningSaveRepository();
      await repository.save(deployedLandingBasin(_start));
      final effects = FakeBackgroundMusicPlayer();
      final audio = AudioManager(
        backgroundMusicPlayer: FakeBackgroundMusicPlayer(),
        soundEffectPlayer: effects,
      );
      addTearDown(audio.dispose);
      await pumpShell(tester, repository: repository, audioManager: audio);
      await tester.tap(find.byKey(const Key('site-card-landingBasin-enter')));
      await tester.pump();

      MineSiteScreen screen() =>
          tester.widget<MineSiteScreen>(find.byType(MineSiteScreen));
      final staleCallback = screen().onMiningImpact!;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      // No frame has delivered the new epoch to the old child yet.
      staleCallback();
      await tester.pump();
      expect(
        effects.playedAssets.where((path) => path == 'audio/mining.wav'),
        isEmpty,
        reason: 'a pre-hide callback must be rejected at the shell boundary',
      );

      await tester.pump();
      await tester.pump();
      screen().onMiningImpact!();
      await tester.pump();
      expect(
        effects.playedAssets.where((path) => path == 'audio/mining.wav'),
        hasLength(1),
      );
    },
  );

  for (final (name, firstAway, totalAway, capped) in const [
    (
      'zero-ore resume segments still add their elapsed time to the report',
      Duration(minutes: 4),
      '6m',
      false,
    ),
    (
      'a merged report shows the per-window cap, not total time accrued',
      Duration(hours: 30),
      '24h 02m',
      true,
    ),
  ]) {
    testWidgets(name, (tester) async {
      final clock = TestClock(_start);
      final repository = DelayedMiningSaveRepository();
      await repository.save(deployedLandingState(_start, cargo: 899));
      await pumpShell(tester, repository: repository, clock: clock);

      repository.delayNextSave = true;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      await repository.saveStarted.future;

      // The interrupted resume fills the remaining cargo.
      clock.now = clock.now.add(firstAway);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      repository.allowSave.complete();
      await tester.pump();
      await tester.pump();

      expect(find.byKey(const Key('offline-return-sheet')), findsNothing);
      expect(
        shellHandles(
          tester,
        ).controller.state.sites[MiningSiteId.landingBasin]!.storedAmount,
        900,
      );

      // Two more minutes produce nothing (full storage) but must count toward
      // the away window.
      clock.now = clock.now.add(const Duration(minutes: 2));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.byKey(const Key('offline-return-sheet')), findsOneWidget);
      expect(find.text('Credited\n$totalAway'), findsOneWidget);
      final cap = find.byKey(const Key('offline-return-cap'));
      if (capped) {
        expect(tester.widget<Text>(cap).data, 'Capped at 24h 00m per window.');
      } else {
        expect(cap, findsNothing);
      }
      expect(
        shellHandles(
          tester,
        ).controller.state.sites[MiningSiteId.landingBasin]!.storedAmount,
        900,
        reason: 'the full-storage segment must not replay stored ore',
      );
    });
  }

  testWidgets(
    'an inactive resume queued behind a slow save leaves the hidden window '
    'for the real resume',
    (tester) async {
      final clock = TestClock(_start);
      final repository = DelayedMiningSaveRepository();
      await repository.save(unlimitedLandingState(_start));
      await pumpShell(
        tester,
        content: unlimitedMiningContent,
        repository: repository,
        clock: clock,
      );

      // Hold the mutation queue open with a checkpoint.
      repository.delayNextSave = true;
      unawaited(shellHandles(tester).controller.checkpoint());
      await repository.saveStarted.future;

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();

      clock.now = clock.now.add(const Duration(minutes: 6));
      repository.allowSave.complete();
      await tester.pump();
      await tester.pump();
      expect(find.byKey(const Key('offline-return-sheet')), findsNothing);
      expect(
        shellHandles(
          tester,
        ).controller.state.sites[MiningSiteId.landingBasin]!.storedAmount,
        0,
        reason: 'the queued event-time boundary excludes the hidden window',
      );

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byKey(const Key('offline-return-sheet')), findsOneWidget);
      expect(find.text('Credited\n6m'), findsOneWidget);
      expect(
        shellHandles(
          tester,
        ).controller.state.sites[MiningSiteId.landingBasin]!.storedAmount,
        closeTo(45, .01),
        reason: 'the six-minute window accrues exactly once',
      );
    },
  );

  testWidgets('a popped shell cannot open a return sheet over the menu', (
    tester,
  ) async {
    final clock = TestClock(_start);
    final repository = DelayedMiningSaveRepository();
    await repository.save(deployedLandingState(_start));
    final audio = AudioManager(
      backgroundMusicPlayer: FakeBackgroundMusicPlayer(),
      soundEffectPlayer: FakeBackgroundMusicPlayer(),
    );
    addTearDown(audio.dispose);
    final alerts = StorageAlerts(platform: FakeStorageAlertPlatform());
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            key: const Key('test-menu'),
            body: Center(
              child: TextButton(
                key: const Key('open-shell'),
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => MiningShell(
                      repository: repository,
                      nowUtc: clock.call,
                      audioManager: audio,
                      storageAlerts: alerts,
                    ),
                  ),
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const Key('open-shell')));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.pump();

    repository.delayNextSave = true;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    await repository.saveStarted.future;
    clock.now = clock.now.add(const Duration(minutes: 6));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();

    tester.state<NavigatorState>(find.byType(Navigator)).pop();
    await tester.pump(const Duration(milliseconds: 100));
    expect(
      find.byType(MiningShell),
      findsOneWidget,
      reason: 'the outgoing shell is still mounted during its exit frame',
    );

    repository.allowSave.complete();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const Key('test-menu')), findsOneWidget);
    expect(find.byKey(const Key('offline-return-sheet')), findsNothing);
  });

  testWidgets(
    'a stale resume retains its away report for the next genuine resume',
    (tester) async {
      final clock = TestClock(_start);
      final repository = DelayedMiningSaveRepository();
      await repository.save(unlimitedLandingState(_start, cargo: 10));
      await pumpShell(
        tester,
        content: unlimitedMiningContent,
        repository: repository,
        clock: clock,
      );

      repository.delayNextSave = true;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      await repository.saveStarted.future;

      clock.now = clock.now.add(const Duration(minutes: 6));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      // A second hide/inactive supersedes the resume while the save is slow.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      repository.allowSave.complete();
      await tester.pump();
      await tester.pump();

      expect(find.byKey(const Key('offline-return-sheet')), findsNothing);
      final cargoAfterStaleResume = shellHandles(
        tester,
      ).controller.state.sites[MiningSiteId.landingBasin]!.storedAmount;
      expect(cargoAfterStaleResume, greaterThan(0));

      // The next genuine resume adds only the new minute, shows the merged
      // seven-minute report, and never re-accrues the stale six-minute window.
      clock.now = clock.now.add(const Duration(minutes: 1));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byKey(const Key('offline-return-sheet')), findsOneWidget);
      expect(find.text('Credited\n7m'), findsOneWidget);
      expect(
        shellHandles(
          tester,
        ).controller.state.sites[MiningSiteId.landingBasin]!.storedAmount,
        closeTo(cargoAfterStaleResume + 7.5, .01),
        reason: 'only the new minute accrued; the first six were not replayed',
      );
    },
  );

  testWidgets('lifecycle resume does not replay passive impacts', (
    tester,
  ) async {
    final clock = TestClock(_start);
    final repository = CountingMiningSaveRepository();
    await repository.save(deployedLandingBasin(clock.now));
    final effects = FakeBackgroundMusicPlayer();
    final audio = AudioManager(
      backgroundMusicPlayer: FakeBackgroundMusicPlayer(),
      soundEffectPlayer: effects,
    );
    addTearDown(audio.dispose);
    await pumpShell(
      tester,
      repository: repository,
      clock: clock,
      audioManager: audio,
    );
    await tester.tap(find.byKey(const Key('site-card-landingBasin-enter')));
    await tester.pump();

    final before = tester
        .widget<MineSiteScreen>(find.byType(MineSiteScreen))
        .impactSequence;

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    clock.now = clock.now.add(const Duration(minutes: 10));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    await tester.pump();

    final after = tester
        .widget<MineSiteScreen>(find.byType(MineSiteScreen))
        .impactSequence;
    expect(after - before, 0);
    expect(effects.playedAssets, ['audio/tap.wav', 'audio/tap.wav']);
    expect(
      shellHandles(
        tester,
      ).controller.state.sites[MiningSiteId.landingBasin]!.storedAmount,
      greaterThan(0),
    );
  });

  testWidgets(
    'a resume queued behind a slow checkpoint that hides again never restarts '
    'the timer or replays impacts',
    (tester) async {
      final clock = TestClock(_start);
      final repository = DelayedMiningSaveRepository();
      await repository.save(deployedLandingBasin(_start));
      final effects = FakeBackgroundMusicPlayer();
      final audio = AudioManager(
        backgroundMusicPlayer: FakeBackgroundMusicPlayer(),
        soundEffectPlayer: effects,
      );
      addTearDown(audio.dispose);
      await pumpShell(
        tester,
        repository: repository,
        clock: clock,
        audioManager: audio,
      );
      await tester.tap(find.byKey(const Key('site-card-landingBasin-enter')));
      await tester.pump();

      MineSiteScreen mineScreen() =>
          tester.widget<MineSiteScreen>(find.byType(MineSiteScreen));
      final beforeEpoch = mineScreen().impactEpoch;
      final beforeSequence = mineScreen().impactSequence;

      // Pause starts a checkpoint whose save is stuck.
      repository.delayNextSave = true;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      await repository.saveStarted.future;

      // Resume queues behind that checkpoint, then a second hide wins.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      await tester.pump();
      repository.allowSave.complete();
      await tester.pump();
      await tester.pump();

      expect(mineScreen().impactEpoch, greaterThan(beforeEpoch));
      expect(mineScreen().impactSequence, beforeSequence);
      expect(find.byType(MineSiteScreen), findsOneWidget);
      expect(find.byKey(const Key('offline-return-sheet')), findsNothing);

      final cargoWhileHidden = shellHandles(
        tester,
      ).controller.state.sites[MiningSiteId.landingBasin]!.storedAmount;
      clock.now = clock.now.add(const Duration(seconds: 30));
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
      expect(
        shellHandles(
          tester,
        ).controller.state.sites[MiningSiteId.landingBasin]!.storedAmount,
        cargoWhileHidden,
        reason: 'a hidden resume must not start the foreground timer',
      );
      expect(
        effects.playedAssets.where((path) => path == 'audio/mining.wav'),
        isEmpty,
      );

      // A later real resume restores foreground ticking.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      await tester.pump();
      final resumedCargo = shellHandles(
        tester,
      ).controller.state.sites[MiningSiteId.landingBasin]!.storedAmount;
      expect(resumedCargo, greaterThan(cargoWhileHidden));
      clock.now = clock.now.add(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
      expect(
        shellHandles(
          tester,
        ).controller.state.sites[MiningSiteId.landingBasin]!.storedAmount,
        closeTo(resumedCargo + 0.125, 1e-9),
      );
    },
  );

  group('animated site impacts', () {
    int impactSequence(WidgetTester tester) => tester
        .widget<MineSiteScreen>(find.byType(MineSiteScreen))
        .impactSequence;

    Future<void> openFrozenBasin(WidgetTester tester) async {
      await tester.tap(find.byKey(const Key('site-card-frozenBasin-enter')));
      await tester.pump();
    }

    /// The deployed save builder per animated site. A closed switch keeps
    /// this loud: a newly animated site without a builder throws instead of
    /// silently losing strike and sound coverage.
    MiningSave Function(DateTime) deployedSaveFor(MiningSiteId siteId) =>
        switch (siteId) {
          MiningSiteId.landingBasin => deployedLandingBasin,
          MiningSiteId.frozenBasin => deployedFrozenBasinState,
          MiningSiteId.carbonRidge => deployedCarbonRidgeState,
          _ => throw StateError('no deployed save builder for ${siteId.name}'),
        };

    for (final siteId in animatedMiningSiteIds) {
      testWidgets(
        'passive ${siteId.name} production strikes once and plays the mining '
        'cue',
        (tester) async {
          final clock = TestClock(_start);
          final repository = CountingMiningSaveRepository();
          await repository.save(deployedSaveFor(siteId)(clock.now));
          final effects = FakeBackgroundMusicPlayer();
          final audio = AudioManager(
            backgroundMusicPlayer: FakeBackgroundMusicPlayer(),
            soundEffectPlayer: effects,
          );
          addTearDown(audio.dispose);
          await warmDepositFrames(
            tester,
            MiningVisuals.depositFramesFor(siteId)!,
          );
          await pumpShell(
            tester,
            repository: repository,
            clock: clock,
            audioManager: audio,
          );
          final enter = find.byKey(Key('site-card-${siteId.name}-enter'));
          await tester.ensureVisible(enter);
          await tester.tap(enter);
          await tester.pump();

          final before = impactSequence(tester);
          await pumpMiningTick(tester, clock);
          expect(impactSequence(tester) - before, 1);
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 500));

          expect(effects.playedAssets, [
            'audio/tap.wav',
            'audio/tap.wav',
            'audio/mining.wav',
          ]);
        },
        skip: kIsWeb,
      );
    }

    testWidgets('closed Frozen Basin production emits no impact', (
      tester,
    ) async {
      final clock = TestClock(_start);
      final initial = deployedFrozenBasinState(clock.now);
      final repository = CountingMiningSaveRepository();
      await repository.save(
        initial.copyWith(
          sites: {
            ...initial.sites,
            MiningSiteId.titaniumHighlands: initial
                .sites[MiningSiteId.titaniumHighlands]!
                .copyWith(
                  stage: MiningSiteStage.built,
                  commissioned: true,
                  mines: openMotherlodeHistory(_historySite),
                ),
          },
        ),
      );
      await pumpShell(tester, repository: repository, clock: clock);
      final titanium = find.byKey(
        const Key('site-card-titaniumHighlands-enter'),
      );
      await tester.ensureVisible(titanium);
      await tester.tap(titanium);
      await tester.pump();

      final before = impactSequence(tester);
      await pumpMiningTick(tester, clock);
      expect(impactSequence(tester) - before, 0);
      expect(
        shellHandles(
          tester,
        ).controller.state.sites[MiningSiteId.frozenBasin]!.storedAmount,
        greaterThan(0),
      );
    });

    testWidgets('unrigged Frozen Basin emits no impact', (tester) async {
      final clock = TestClock(_start);
      final repository = CountingMiningSaveRepository();
      await repository.save(
        deployedFrozenBasinState(clock.now, withRig: false),
      );
      await pumpShell(tester, repository: repository, clock: clock);
      await openFrozenBasin(tester);

      final before = impactSequence(tester);
      await pumpMiningTick(tester, clock);
      expect(impactSequence(tester) - before, 0);
    });

    testWidgets('already-full Frozen Basin emits no impact', (tester) async {
      final clock = TestClock(_start);
      final content = MiningContentRegistry.stellarMining();
      final capacity = content.effectiveSiteCapacity(MiningSiteId.frozenBasin, [
        (tier: RigTier.t1, depositSize: 1),
      ], 0);
      final repository = CountingMiningSaveRepository();
      await repository.save(
        deployedFrozenBasinState(clock.now, cargo: capacity),
      );
      await pumpShell(tester, repository: repository, clock: clock);
      await openFrozenBasin(tester);

      final before = impactSequence(tester);
      await pumpMiningTick(tester, clock);
      expect(impactSequence(tester) - before, 0);
    });

    testWidgets('lifecycle resume emits no Frozen Basin impact', (
      tester,
    ) async {
      final clock = TestClock(_start);
      final repository = CountingMiningSaveRepository();
      await repository.save(deployedFrozenBasinState(clock.now));
      await pumpShell(tester, repository: repository, clock: clock);
      await openFrozenBasin(tester);

      final before = impactSequence(tester);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      clock.now = clock.now.add(const Duration(minutes: 10));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      await tester.pump();

      expect(impactSequence(tester) - before, 0);
      expect(
        shellHandles(
          tester,
        ).controller.state.sites[MiningSiteId.frozenBasin]!.storedAmount,
        greaterThan(0),
      );
    });

    testWidgets(
      'leaving Landing Basin for Frozen Basin waits for the next tick',
      (tester) async {
        final clock = TestClock(_start);
        final frozen = deployedFrozenBasinState(clock.now);
        final repository = CountingMiningSaveRepository();
        await repository.save(
          frozen.copyWith(
            activePlanetId: MiningPlanetId.homeworld,
            sites: {
              ...frozen.sites,
              MiningSiteId.landingBasin: frozen
                  .sites[MiningSiteId.landingBasin]!
                  .copyWith(
                    rigPlacements: [
                      MiningRigPlacement(
                        tier: RigTier.t1,
                        cell: landingRigCell,
                      ),
                    ],
                  ),
            },
          ),
        );
        await pumpShell(tester, repository: repository, clock: clock);
        await tester.tap(find.byKey(const Key('site-card-landingBasin-enter')));
        await tester.pump();
        await pumpMiningTick(tester, clock);

        await tester.tap(find.byKey(const Key('mining-nav-starMap')));
        await tester.pump();
        final travel = find.byKey(
          const Key('mining-star-map-travel-lunarFrontier'),
        );
        await tester.ensureVisible(travel);
        await tester.tap(travel);
        await tester.pump(const Duration(milliseconds: 300));
        await tester.tap(find.byKey(const Key('mining-nav-siteDeck')));
        await tester.pump();
        await openFrozenBasin(tester);

        final opened = impactSequence(tester);
        await tester.pump(const Duration(milliseconds: 300));
        expect(impactSequence(tester), opened);
        await pumpMiningTick(tester, clock);
        expect(impactSequence(tester) - opened, 1);
      },
    );
  });

  testWidgets('tapping an empty dock bay rejects with guidance', (
    tester,
  ) async {
    final repository = CountingMiningSaveRepository();
    await repository.save(MiningSave.initial(nowUtc: _start));
    final effects = FakeBackgroundMusicPlayer();
    final audio = AudioManager(
      backgroundMusicPlayer: FakeBackgroundMusicPlayer(),
      soundEffectPlayer: effects,
    );
    addTearDown(audio.dispose);
    await pumpShell(tester, repository: repository, audioManager: audio);
    await tester.tap(find.byKey(const Key('site-card-landingBasin-enter')));
    await tester.pump();

    // The keyed Container is clipped inside the bay's MiningHex, so tap the
    // InkWell ancestor that actually receives the gesture.
    final emptyBay = find.ancestor(
      of: find.byKey(const ValueKey<String>('b3')),
      matching: find.byType(InkWell),
    );
    await tester.tap(emptyBay);
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('Select an occupied rig bay.'), findsOneWidget);
    expect(effects.playedAssets, [
      'audio/tap.wav',
      'audio/tap.wav',
      'audio/reject.wav',
    ]);
  });

  testWidgets('tapping a mismatched dock rig reselects it', (tester) async {
    final initial = MiningSave.initial(nowUtc: _start);
    final repository = CountingMiningSaveRepository();
    await repository.save(
      initial.copyWith(
        docks: {
          ...initial.docks,
          MiningPlanetId.homeworld: {
            ...initial.docks[MiningPlanetId.homeworld]!,
            DockBayId.b2: RigTier.t2,
          },
        },
      ),
    );
    final effects = FakeBackgroundMusicPlayer();
    final audio = AudioManager(
      backgroundMusicPlayer: FakeBackgroundMusicPlayer(),
      soundEffectPlayer: effects,
    );
    addTearDown(audio.dispose);
    await pumpShell(tester, repository: repository, audioManager: audio);
    await tester.tap(find.byKey(const Key('site-card-landingBasin-enter')));
    await tester.pump();

    await tester.tap(find.byKey(const ValueKey<String>('b1')));
    await tester.tap(find.byKey(const ValueKey<String>('b2')));
    await tester.pump(const Duration(milliseconds: 300));

    expect(
      find.bySemanticsLabel('Dock bay B2: Selected T2 rig.'),
      findsOneWidget,
    );
    expect(effects.playedAssets, [
      'audio/tap.wav',
      'audio/tap.wav',
      'audio/tap.wav',
      'audio/tap.wav',
    ]);
  });

  testWidgets('a second stale sale rejects once cargo is gone', (tester) async {
    final repository = CountingMiningSaveRepository();
    await repository.save(deployedLandingState(_start, cargo: 10));
    final effects = FakeBackgroundMusicPlayer();
    final audio = AudioManager(
      backgroundMusicPlayer: FakeBackgroundMusicPlayer(),
      soundEffectPlayer: effects,
    );
    addTearDown(audio.dispose);
    await pumpShell(tester, repository: repository, audioManager: audio);

    await tester.tap(find.byKey(const Key('site-card-landingBasin-enter')));
    await tester.pump();
    final sell = find.byKey(const Key('mine-site-sell'));
    // tester.tap does not pump a frame, so the still-enabled button can be
    // tapped again after the first sale settles and empties the cargo.
    await tester.tap(sell);
    await tester.binding.idle();
    await tester.tap(sell);
    await tester.pump(const Duration(milliseconds: 300));

    final state = shellHandles(tester).controller.state;
    expect(state.cash, 140);
    expect(find.text('No cargo to sell.'), findsOneWidget);
    expect(effects.playedAssets, [
      'audio/tap.wav',
      'audio/tap.wav',
      'audio/sale.wav',
      'audio/reject.wav',
    ]);
  });

  testWidgets('a failed sale write reports and rejects', (tester) async {
    final repository = DelayedMiningSaveRepository();
    await repository.save(deployedLandingState(_start, cargo: 10));
    final effects = FakeBackgroundMusicPlayer();
    final audio = AudioManager(
      backgroundMusicPlayer: FakeBackgroundMusicPlayer(),
      soundEffectPlayer: effects,
    );
    addTearDown(audio.dispose);
    await pumpShell(tester, repository: repository, audioManager: audio);

    await tester.tap(find.byKey(const Key('site-card-landingBasin-enter')));
    await tester.pump();
    repository.delayNextSave = true;
    await tester.tap(find.byKey(const Key('mine-site-sell')));
    await repository.saveStarted.future;
    repository.allowSave.completeError(StateError('save failed'));
    await tester.pump(const Duration(milliseconds: 300));

    final state = shellHandles(tester).controller.state;
    expect(state.cash, 100);
    expect(state.sites[MiningSiteId.landingBasin]!.storedAmount, 10);
    expect(find.text('Sale failed.'), findsOneWidget);
    expect(effects.playedAssets, [
      'audio/tap.wav',
      'audio/tap.wav',
      'audio/reject.wav',
    ]);
  });

  testWidgets(
    'a rejected purchase dismisses the sheet so the failure is visible',
    (tester) async {
      final repository = DelayedMiningSaveRepository();
      await repository.save(homeworldMasteredState(_start, cash: 1_000));
      final effects = FakeBackgroundMusicPlayer();
      final audio = AudioManager(
        backgroundMusicPlayer: FakeBackgroundMusicPlayer(),
        soundEffectPlayer: effects,
      );
      addTearDown(audio.dispose);
      await pumpShell(tester, repository: repository, audioManager: audio);
      tester.view.physicalSize = const Size(430, 932);
      await tester.pump();

      shellHandles(tester).openTechnology();
      await tester.pumpAndSettle();
      final sheet = find.byKey(const Key('mining-technology-sheet'));
      expect(sheet, findsOneWidget);

      repository.delayNextSave = true;
      final buy = find.byKey(const Key('mining-technology-buy-extraction'));
      await tester.tap(buy);
      await repository.saveStarted.future;
      await tester.pump();

      // The button disables while the save is in flight.
      final inFlightButton = tester.widget<ElevatedButton>(
        find.descendant(of: buy, matching: find.byType(ElevatedButton)),
      );
      expect(inFlightButton.onPressed, isNull);

      repository.allowSave.completeError(StateError('save failed'));
      await tester.pumpAndSettle();

      // The covering sheet is dismissed so the failure panel is visible on
      // the shell, and the rejection plays audio without mutating.
      expect(sheet, findsNothing);
      expect(find.text('Action failed.'), findsOneWidget);
      final state = shellHandles(tester).controller.state;
      expect(state.technology.extraction, 0);
      expect(state.cash, 1_000);
      expect(effects.playedAssets, contains('audio/reject.wav'));
    },
  );

  testWidgets(
    'a successful technology purchase updates the sheet in place and shows no toast',
    (tester) async {
      final repository = CountingMiningSaveRepository();
      await repository.save(homeworldMasteredState(_start, cash: 1_000));
      final effects = FakeBackgroundMusicPlayer();
      final audio = AudioManager(
        backgroundMusicPlayer: FakeBackgroundMusicPlayer(),
        soundEffectPlayer: effects,
      );
      addTearDown(audio.dispose);
      await pumpShell(tester, repository: repository, audioManager: audio);
      tester.view.physicalSize = const Size(430, 932);
      await tester.pump();

      shellHandles(tester).openTechnology();
      await tester.pumpAndSettle();

      final buy = find.byKey(const Key('mining-technology-buy-extraction'));
      await tester.tap(buy);
      await tester.pumpAndSettle();

      // No feedback panel is queued behind the modal sheet.
      expect(find.text('Technology upgraded.'), findsNothing);
      expect(_resultPanel, findsNothing);
      final state = shellHandles(tester).controller.state;
      expect(state.technology.extraction, 1);
      expect(effects.playedAssets, contains('audio/upgrade.wav'));

      // Dismiss the sheet and ensure no stale feedback appears on the shell.
      await tester.tap(find.bySemanticsLabel('Close Technology'));
      await tester.pumpAndSettle();
      expect(find.text('Technology upgraded.'), findsNothing);
      expect(_resultPanel, findsNothing);
    },
  );

  testWidgets('a late purchase failure reports once the sheet is dismissed', (
    tester,
  ) async {
    final repository = DelayedMiningSaveRepository();
    await repository.save(homeworldMasteredState(_start, cash: 1_000));
    final effects = FakeBackgroundMusicPlayer();
    final audio = AudioManager(
      backgroundMusicPlayer: FakeBackgroundMusicPlayer(),
      soundEffectPlayer: effects,
    );
    addTearDown(audio.dispose);
    await pumpShell(tester, repository: repository, audioManager: audio);
    tester.view.physicalSize = const Size(430, 932);
    await tester.pump();

    shellHandles(tester).openTechnology();
    await tester.pumpAndSettle();

    repository.delayNextSave = true;
    await tester.tap(find.byKey(const Key('mining-technology-buy-extraction')));
    await repository.saveStarted.future;

    await tester.tap(find.bySemanticsLabel('Close Technology'));
    await tester.pumpAndSettle();

    repository.allowSave.completeError(StateError('save failed'));
    await tester.pumpAndSettle();

    expect(find.text('Action failed.'), findsOneWidget);
    final state = shellHandles(tester).controller.state;
    expect(state.technology.extraction, 0);
    expect(state.cash, 1_000);
    expect(effects.playedAssets.last, 'audio/reject.wav');
  });

  testWidgets('a failed sale leaves a sheet opened during the save intact', (
    tester,
  ) async {
    final repository = DelayedMiningSaveRepository();
    await repository.save(deployedLandingState(_start, cargo: 10));
    final effects = FakeBackgroundMusicPlayer();
    final audio = AudioManager(
      backgroundMusicPlayer: FakeBackgroundMusicPlayer(),
      soundEffectPlayer: effects,
    );
    addTearDown(audio.dispose);
    await pumpShell(tester, repository: repository, audioManager: audio);

    await tester.tap(find.byKey(const Key('site-card-landingBasin-enter')));
    await tester.pump();
    repository.delayNextSave = true;
    await tester.tap(find.byKey(const Key('mine-site-sell')));
    await repository.saveStarted.future;

    // The sale was launched from the Mine Site surface, so a sheet opened
    // while its save is in flight is not the initiating route and must not
    // be popped when the failure lands. Landing Basin's animated layer keeps
    // scheduling frames, so the sheet entrance is pumped rather than settled.
    shellHandles(tester).openSettings();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    final settingsSheet = find.byKey(const Key('mining-settings-sheet'));
    expect(settingsSheet, findsOneWidget);

    repository.allowSave.completeError(StateError('save failed'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();

    expect(settingsSheet, findsOneWidget);
    expect(find.text('Sale failed.'), findsOneWidget);
    final state = shellHandles(tester).controller.state;
    expect(state.cash, 100);
    expect(state.sites[MiningSiteId.landingBasin]!.storedAmount, 10);
    expect(effects.playedAssets.last, 'audio/reject.wav');
  });

  testWidgets('a late purchase failure leaves a different sheet intact', (
    tester,
  ) async {
    final repository = DelayedMiningSaveRepository();
    await repository.save(homeworldMasteredState(_start, cash: 1_000));
    final effects = FakeBackgroundMusicPlayer();
    final audio = AudioManager(
      backgroundMusicPlayer: FakeBackgroundMusicPlayer(),
      soundEffectPlayer: effects,
    );
    addTearDown(audio.dispose);
    await pumpShell(tester, repository: repository, audioManager: audio);
    tester.view.physicalSize = const Size(430, 932);
    await tester.pump();

    shellHandles(tester).openTechnology();
    await tester.pumpAndSettle();

    repository.delayNextSave = true;
    await tester.tap(find.byKey(const Key('mining-technology-buy-extraction')));
    await repository.saveStarted.future;

    // The initiating Technology sheet was already dismissed and replaced
    // by Settings before the save failed, so the failure reports without
    // popping the current route.
    await tester.tap(find.bySemanticsLabel('Close Technology'));
    await tester.pumpAndSettle();
    shellHandles(tester).openSettings();
    await tester.pumpAndSettle();
    final settingsSheet = find.byKey(const Key('mining-settings-sheet'));
    expect(settingsSheet, findsOneWidget);

    repository.allowSave.completeError(StateError('save failed'));
    await tester.pumpAndSettle();

    expect(settingsSheet, findsOneWidget);
    expect(find.text('Action failed.'), findsOneWidget);
    final state = shellHandles(tester).controller.state;
    expect(state.technology.extraction, 0);
    expect(state.cash, 1_000);
    expect(effects.playedAssets.last, 'audio/reject.wav');
  });

  testWidgets('a second stale spawn reports the failure politely', (
    tester,
  ) async {
    final repository = CountingMiningSaveRepository();
    await repository.save(
      MiningSave.initial(nowUtc: _start).copyWith(cash: 25),
    );
    final effects = FakeBackgroundMusicPlayer();
    final audio = AudioManager(
      backgroundMusicPlayer: FakeBackgroundMusicPlayer(),
      soundEffectPlayer: effects,
    );
    addTearDown(audio.dispose);
    await pumpShell(tester, repository: repository, audioManager: audio);
    await tester.tap(find.byKey(const Key('site-card-landingBasin-enter')));
    await tester.pump();

    final spawn = find.byKey(const Key('fleet-dock-spawn'));
    // The first spawn drains cash to zero; the still-enabled stale button
    // then reaches the controller and returns a failure result.
    await tester.tap(spawn);
    await tester.binding.idle();
    await tester.tap(spawn);
    await tester.pump(const Duration(milliseconds: 300));

    final state = shellHandles(tester).controller.state;
    expect(state.cash, 0);
    expect(state.docks[MiningPlanetId.homeworld]![DockBayId.b3], RigTier.t1);
    expect(state.docks[MiningPlanetId.homeworld]![DockBayId.b4], isNull);
    expect(find.text('Not enough cash.'), findsOneWidget);
    expect(effects.playedAssets, [
      'audio/tap.wav',
      'audio/tap.wav',
      'audio/rig.wav',
      'audio/reject.wav',
    ]);
  });

  group('next-goal strip', () {
    testWidgets('fresh save reaches the Landing Basin Motherlode', (
      tester,
    ) async {
      await pumpShell(tester);

      expect(
        _inGoalStrip(find.textContaining('Reach the Landing Basin Motherlode')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const Key('site-deck-next-goal')));
      await tester.pump();

      expect(find.byType(MineSiteScreen), findsOneWidget);
      expect(
        tester.widget<MineSiteScreen>(find.byType(MineSiteScreen)).view.siteId,
        MiningSiteId.landingBasin,
      );
    });

    // A drag never auto-scrolls, so the goal's opening frame must hold the
    // first idle rig and the Motherlode's lowest drop row in one clear band
    // whenever they fit.
    for (final config in const [
      (size: Size(360, 640), padding: EdgeInsets.zero),
      (size: Size(390, 844), padding: EdgeInsets.only(top: 47, bottom: 34)),
      (size: Size(412, 915), padding: EdgeInsets.zero),
      (size: Size(874, 402), padding: EdgeInsets.only(left: 47, right: 47)),
    ]) {
      for (final fixture in [
        // A dry lode: two rows under the drop row.
        (
          name: 'a lode rig',
          dry: const [10],
          cells: const <int, MiningGridCell>{},
          fits: config.size.width < 800,
        ),
        // Dry seams: eight rows under it.
        (
          name: 'seam rigs',
          dry: const [6, 7],
          cells: const <int, MiningGridCell>{},
          fits: config.size == const Size(412, 915),
        ),
        // A rig on the row under the dry lode: six rows under the drop row.
        (
          name: 'a rig under the lode',
          dry: const [10],
          cells: const {10: MiningGridCell(0, 12)},
          fits: config.size == const Size(412, 915),
        ),
      ]) {
        testWidgets('the Motherlode goal opens ${fixture.name} usable at '
            '${config.size} ${config.padding}', (tester) async {
          final repository = CountingMiningSaveRepository();
          await repository.save(
            idleBelowMotherlodeState(
              _start,
              dryDeposits: fixture.dry,
              rigCells: fixture.cells,
            ),
          );
          await pumpShell(
            tester,
            repository: repository,
            viewport: config.size,
            safeArea: config.padding,
            useViewSafeArea: true,
          );
          expect(
            _inGoalStrip(
              find.textContaining('Reach the Landing Basin Motherlode'),
            ),
            findsOneWidget,
          );
          await tester.tap(find.byKey(const Key('site-deck-next-goal')));
          await tester.pump();
          await tester.pump();

          final view = tester
              .widget<MineSiteScreen>(find.byType(MineSiteScreen))
              .view;
          final idle = [
            for (final rig in view.rigs)
              if (rig.isIdle) rig.placement.cell,
          ]..sort((a, b) => a.y != b.y ? a.y - b.y : a.x - b.x);
          expect(idle, isNotEmpty);
          _expectGridCellClearOfChrome(tester, idle.first);
          if (!fixture.fits) return;
          final site = MiningContentRegistry.stellarMining().site(
            MiningSiteId.landingBasin,
          );
          final dropCell = site.perimeterCellsByDeposit[site.deposits.last]!
              .reduce((best, cell) => cell.y > best.y ? cell : best);
          _expectGridCellClearOfChrome(tester, dropCell);
          expect(
            gridCellRect(tester, dropCell).top,
            greaterThanOrEqualTo(
              tester.getRect(find.byKey(const Key('mine-site-cargo'))).bottom -
                  .01,
            ),
          );
        });
      }
    }

    testWidgets('a Surveying goal opens the Technology sheet', (tester) async {
      final repository = CountingMiningSaveRepository();
      await repository.save(
        homeworldMasteredState(
          _start,
          cash: 400,
          surveyedPlanets: const {MiningPlanetId.lunarFrontier},
        ),
      );
      await pumpShell(tester, repository: repository);

      expect(
        _inGoalStrip(find.textContaining('Research Surveying 1')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const Key('site-deck-next-goal')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('mining-technology-sheet')), findsOneWidget);
      expect(
        find.byKey(const Key('mining-technology-buy-surveying')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('mining-technology-buy-extraction')),
        findsNothing,
      );
    });

    testWidgets('technology navigation without a goal defaults to Extraction', (
      tester,
    ) async {
      await pumpShell(tester);

      shellHandles(tester).openTechnology();
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('mining-technology-buy-extraction')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('mining-technology-buy-surveying')),
        findsNothing,
      );
    });

    testWidgets(
      'consecutive purchases update the open Technology sheet in place',
      (tester) async {
        final repository = CountingMiningSaveRepository();
        await repository.save(
          homeworldMasteredState(
            _start,
            cash: 1_000,
            surveyedPlanets: const {MiningPlanetId.lunarFrontier},
          ),
        );
        final effects = FakeBackgroundMusicPlayer();
        final audio = AudioManager(
          backgroundMusicPlayer: FakeBackgroundMusicPlayer(),
          soundEffectPlayer: effects,
        );
        addTearDown(audio.dispose);
        final hapticCalls = <MethodCall>[];
        TestWidgetsFlutterBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, (call) async {
              if (call.method == 'HapticFeedback.vibrate') {
                hapticCalls.add(call);
              }
              return null;
            });
        addTearDown(() {
          TestWidgetsFlutterBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(SystemChannels.platform, null);
        });
        await pumpShell(tester, repository: repository, audioManager: audio);
        tester.view.physicalSize = const Size(430, 932);
        await tester.pump();

        await tester.tap(find.byKey(const Key('site-deck-next-goal')));
        await tester.pumpAndSettle();

        final sheet = find.byKey(const Key('mining-technology-sheet'));
        final buySurveying = find.byKey(
          const Key('mining-technology-buy-surveying'),
        );
        expect(sheet, findsOneWidget);
        expect(buySurveying, findsOneWidget);
        expect(find.text('No site or frontier at this level'), findsOneWidget);
        expect(
          find.text('Next: No new site or frontier at this level'),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: sheet,
            matching: find.bySemanticsLabel(
              RegExp(r'^Surveying level 1, next'),
            ),
          ),
          findsOneWidget,
        );
        final node1 = find.descendant(
          of: sheet,
          matching: find.byKey(const Key('technology-node-surveying-1')),
        );
        expect(
          find.descendant(of: node1, matching: find.text('1')),
          findsOneWidget,
        );
        expect(tester.widget<MiningHex>(node1).fill, const Color(0xFF0E1828));
        expect(tester.widget<MiningHex>(node1).border, MiningTheme.warning);
        expect(
          tester
              .widget<Text>(
                find.descendant(of: node1, matching: find.text('1')),
              )
              .style
              ?.color,
          MiningTheme.warning,
        );
        expect(
          find.ancestor(
            of: node1,
            matching: find.byWidgetPredicate(
              (widget) =>
                  widget is Transform &&
                  (widget.transform.getMaxScaleOnAxis() - 1.12).abs() < 0.001,
            ),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(of: buySurveying, matching: find.text('300')),
          findsOneWidget,
        );

        await tester.tap(buySurveying);
        await tester.pump(const Duration(milliseconds: 300));

        expect(sheet, findsOneWidget);
        expect(buySurveying, findsOneWidget);
        expect(find.text('No site or frontier at this level'), findsOneWidget);
        expect(
          find.text('Next: No new site or frontier at this level'),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: sheet,
            matching: find.bySemanticsLabel(
              RegExp(r'^Surveying level 1, owned'),
            ),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: sheet,
            matching: find.bySemanticsLabel(
              RegExp(r'^Surveying level 2, next'),
            ),
          ),
          findsOneWidget,
        );
        expect(tester.widget<MiningHex>(node1).fill, MiningTheme.accent);
        expect(tester.widget<MiningHex>(node1).border, MiningTheme.accent);
        expect(
          tester
              .widget<Text>(
                find.descendant(of: node1, matching: find.text('1')),
              )
              .style
              ?.color,
          const Color(0xFF04121A),
        );
        expect(
          find.ancestor(
            of: node1,
            matching: find.byWidgetPredicate(
              (widget) =>
                  widget is Transform &&
                  (widget.transform.getMaxScaleOnAxis() - 1.12).abs() < 0.001,
            ),
          ),
          findsNothing,
        );
        final node2 = find.descendant(
          of: sheet,
          matching: find.byKey(const Key('technology-node-surveying-2')),
        );
        expect(
          find.descendant(of: node2, matching: find.text('2')),
          findsOneWidget,
        );
        expect(tester.widget<MiningHex>(node2).fill, const Color(0xFF0E1828));
        expect(tester.widget<MiningHex>(node2).border, MiningTheme.warning);
        expect(
          tester
              .widget<Text>(
                find.descendant(of: node2, matching: find.text('2')),
              )
              .style
              ?.color,
          MiningTheme.warning,
        );
        expect(
          find.ancestor(
            of: node2,
            matching: find.byWidgetPredicate(
              (widget) =>
                  widget is Transform &&
                  (widget.transform.getMaxScaleOnAxis() - 1.12).abs() < 0.001,
            ),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(of: buySurveying, matching: find.text('700')),
          findsOneWidget,
        );
        expect(shellHandles(tester).controller.state.technology.surveying, 1);
        expect(shellHandles(tester).controller.state.cash, 700);

        await tester.tap(buySurveying);
        await tester.pump(const Duration(milliseconds: 300));

        expect(sheet, findsOneWidget);
        expect(buySurveying, findsOneWidget);
        expect(find.text('No site or frontier at this level'), findsOneWidget);
        expect(find.text('Next: Needed for Lunar Frontier'), findsOneWidget);
        expect(
          find.descendant(
            of: sheet,
            matching: find.bySemanticsLabel(
              RegExp(r'^Surveying level 2, owned'),
            ),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: sheet,
            matching: find.bySemanticsLabel(
              RegExp(r'^Surveying level 3, next'),
            ),
          ),
          findsOneWidget,
        );
        expect(tester.widget<MiningHex>(node2).fill, MiningTheme.accent);
        expect(tester.widget<MiningHex>(node2).border, MiningTheme.accent);
        expect(
          tester
              .widget<Text>(
                find.descendant(of: node2, matching: find.text('2')),
              )
              .style
              ?.color,
          const Color(0xFF04121A),
        );
        final node3 = find.descendant(
          of: sheet,
          matching: find.byKey(const Key('technology-node-surveying-3')),
        );
        expect(
          find.descendant(of: node3, matching: find.text('3')),
          findsOneWidget,
        );
        expect(tester.widget<MiningHex>(node3).fill, const Color(0xFF0E1828));
        expect(tester.widget<MiningHex>(node3).border, MiningTheme.warning);
        expect(
          tester
              .widget<Text>(
                find.descendant(of: node3, matching: find.text('3')),
              )
              .style
              ?.color,
          MiningTheme.warning,
        );
        expect(
          find.ancestor(
            of: node3,
            matching: find.byWidgetPredicate(
              (widget) =>
                  widget is Transform &&
                  (widget.transform.getMaxScaleOnAxis() - 1.12).abs() < 0.001,
            ),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(of: buySurveying, matching: find.text('1,500')),
          findsOneWidget,
        );
        expect(find.text('Need 1,500 cash.'), findsOneWidget);
        final button = tester.widget<ElevatedButton>(
          find.descendant(
            of: buySurveying,
            matching: find.byType(ElevatedButton),
          ),
        );
        expect(button.onPressed, isNull);
        expect(shellHandles(tester).controller.state.technology.surveying, 2);
        expect(shellHandles(tester).controller.state.cash, 0);
        expect(
          effects.playedAssets.where((path) => path == 'audio/upgrade.wav'),
          hasLength(2),
        );
        expect(
          hapticCalls
              .where(
                (call) => call.arguments == 'HapticFeedbackType.lightImpact',
              )
              .length,
          2,
        );

        await tester.tap(buySurveying);
        await tester.pump(const Duration(milliseconds: 300));
        expect(shellHandles(tester).controller.state.technology.surveying, 2);
        expect(
          effects.playedAssets.where((path) => path == 'audio/upgrade.wav'),
          hasLength(2),
        );
      },
    );

    testWidgets('a planet goal opens the Star map', (tester) async {
      final repository = CountingMiningSaveRepository();
      await repository.save(
        homeworldMasteredState(_start, surveying: 3, cash: 3_000),
      );
      await pumpShell(tester, repository: repository);

      expect(
        _inGoalStrip(find.textContaining('Survey Lunar Frontier')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const Key('site-deck-next-goal')));
      await tester.pump();

      expect(find.byKey(const Key('star-map-screen')), findsOneWidget);
      expect(find.byKey(const Key('site-deck-next-goal')), findsNothing);
    });

    testWidgets('Technology reads an unsurveyed frontier generically', (
      tester,
    ) async {
      final repository = CountingMiningSaveRepository();
      await repository.save(
        homeworldMasteredState(_start, surveying: 2, cash: 1_000),
      );
      await pumpShell(tester, repository: repository);

      shellHandles(
        tester,
      ).openTechnology(initialTrack: TechnologyTrack.surveying);
      await tester.pumpAndSettle();

      expect(find.text('Next: Needed for an unsurveyed body'), findsOneWidget);
      expect(find.text('Next: Needed for Lunar Frontier'), findsNothing);
    });

    testWidgets('the goal follows foreground accrual and sales', (
      tester,
    ) async {
      final repository = CountingMiningSaveRepository();
      await repository.save(deployedLandingState(_start).copyWith(cash: 20));
      final clock = TestClock(_start);
      await pumpShell(tester, repository: repository, clock: clock);

      expect(_inGoalStrip(find.text('Survey it next.')), findsOneWidget);

      // The pocket produces 0.125/s and dries at 60 s (600 HP at 10 per
      // second): 7.5 gold is worth 30 cash, and 20 + 30 covers the 40
      // Carbon Ridge survey.
      await pumpMiningTick(tester, clock, elapsed: const Duration(seconds: 60));
      expect(
        _inGoalStrip(find.text('Sell cargo to afford it.')),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const Key('site-deck-sell')));
      await tester.pump(const Duration(milliseconds: 300));
      expect(_inGoalStrip(find.text('Ready to survey.')), findsOneWidget);
      expect(shellHandles(tester).controller.state.cash, 50);
    });

    testWidgets('kept cargo does not count toward sell-would-afford', (
      tester,
    ) async {
      final repository = CountingMiningSaveRepository();
      final base = deployedLandingState(_start).copyWith(cash: 20);
      await repository.save(
        base.copyWith(keep: {...base.keep, ResourceType.gold: 7}),
      );
      final clock = TestClock(_start);
      await pumpShell(tester, repository: repository, clock: clock);

      // 60 s produces 7.5 Gold (30 cash), which with 20 cash would cover the
      // 40 Carbon Ridge survey. Keeping 7 Gold sells only 0.5 Gold (2 cash),
      // so the kept-adjusted sale value cannot afford it.
      await pumpMiningTick(tester, clock, elapsed: const Duration(seconds: 60));
      expect(_inGoalStrip(find.text('Sell cargo to afford it.')), findsNothing);
      expect(_inGoalStrip(find.text('Survey it next.')), findsOneWidget);
    });
  });

  group('storage-full alerts', () {
    /// Staffs Landing Basin's first pocket through the Mine Site, the
    /// shell's only successful first-placement path in a fresh save.
    Future<void> staffLandingBasin(WidgetTester tester) async {
      await tester.tap(find.byKey(const Key('site-card-landingBasin-enter')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey<String>('b1')));
      await tester.pump();
      await tapGridCell(tester, landingRigCell);
      await tester.pump(const Duration(milliseconds: 300));
    }

    testWidgets('initialization cancels stale alerts', (tester) async {
      final platform = FakeStorageAlertPlatform();
      await pumpShell(tester, storageAlerts: StorageAlerts(platform: platform));

      expect(platform.cancelAllCount, 1);
      expect(platform.scheduleCount, 0);
      expect(tester.takeException(), isNull);
    });

    testWidgets('first placement requests permission when alerts are enabled', (
      tester,
    ) async {
      final platform = FakeStorageAlertPlatform();
      await pumpShell(tester, storageAlerts: StorageAlerts(platform: platform));

      await staffLandingBasin(tester);

      expect(
        shellHandles(
          tester,
        ).controller.state.sites[MiningSiteId.landingBasin]!.commissioned,
        isFalse,
        reason: 'production starts before commissioning',
      );
      expect(platform.requestPermissionCount, 1);
    });

    testWidgets('disabled-at-first-placement never requests permission', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({
        'notifications.storageFullEnabled': false,
      });
      final platform = FakeStorageAlertPlatform();
      await pumpShell(tester, storageAlerts: StorageAlerts(platform: platform));

      await staffLandingBasin(tester);

      expect(
        shellHandles(
          tester,
        ).controller.state.sites[MiningSiteId.landingBasin]!.commissioned,
        isFalse,
      );
      expect(platform.requestPermissionCount, 0);
    });

    testWidgets('a failed first placement requests no permission', (
      tester,
    ) async {
      final repository = DelayedMiningSaveRepository();
      final platform = FakeStorageAlertPlatform();
      await pumpShell(
        tester,
        repository: repository,
        storageAlerts: StorageAlerts(platform: platform),
      );
      await tester.tap(find.byKey(const Key('site-card-landingBasin-enter')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey<String>('b1')));
      await tester.pump();
      repository.delayNextSave = true;
      await tapGridCell(tester, landingRigCell);
      await repository.saveStarted.future;
      repository.allowSave.completeError(StateError('save failed'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(
        shellHandles(
          tester,
        ).controller.state.sites[MiningSiteId.landingBasin]!.rigPlacements,
        isEmpty,
      );
      expect(platform.requestPermissionCount, 0);
    });

    testWidgets('a reloaded staffed site requests no permission', (
      tester,
    ) async {
      final repository = CountingMiningSaveRepository();
      await repository.save(unlimitedLandingState(_start));
      final platform = FakeStorageAlertPlatform();
      await pumpShell(
        tester,
        repository: repository,
        storageAlerts: StorageAlerts(platform: platform),
      );

      expect(
        shellHandles(
          tester,
        ).controller.state.sites[MiningSiteId.landingBasin]!.rigPlacements,
        isNotEmpty,
      );
      expect(platform.requestPermissionCount, 0);
    });

    testWidgets(
      'a second placement and Motherlode arrival neither re-prompt nor '
      'skip the milestone cue',
      (tester) async {
        final repository = CountingMiningSaveRepository();
        final initial = MiningSave.initial(nowUtc: _start);
        await repository.save(
          initial.copyWith(
            sites: {
              ...initial.sites,
              MiningSiteId.landingBasin: initial
                  .sites[MiningSiteId.landingBasin]!
                  .copyWith(
                    stage: MiningSiteStage.built,
                    mines: openMotherlodeHistory(_historySite),
                  ),
            },
          ),
        );
        final platform = FakeStorageAlertPlatform();
        final effects = FakeBackgroundMusicPlayer();
        final audio = AudioManager(
          backgroundMusicPlayer: FakeBackgroundMusicPlayer(),
          soundEffectPlayer: effects,
        );
        addTearDown(audio.dispose);
        await pumpShell(
          tester,
          repository: repository,
          audioManager: audio,
          storageAlerts: StorageAlerts(platform: platform),
        );

        await staffLandingBasin(tester);
        expect(platform.requestPermissionCount, 1);
        expect(
          shellHandles(
            tester,
          ).controller.state.sites[MiningSiteId.landingBasin]!.commissioned,
          isFalse,
        );

        await tester.tap(find.byKey(const ValueKey<String>('b2')));
        await tester.pump();
        await tapGridCell(tester, _landingMotherlodeCell);
        await tester.pump(const Duration(milliseconds: 300));

        final state = shellHandles(tester).controller.state;
        expect(state.sites[MiningSiteId.landingBasin]!.commissioned, isTrue);
        expect(
          state.sites[MiningSiteId.landingBasin]!.rigPlacements,
          hasLength(2),
        );
        expect(platform.requestPermissionCount, 1);
        expect(effects.playedAssets.last, 'audio/milestone.wav');
        expect(
          effects.playedAssets.where((path) => path == 'audio/milestone.wav'),
          hasLength(1),
        );
      },
    );

    testWidgets('first placement arms the early operational forecast', (
      tester,
    ) async {
      final content = MiningContentRegistry.stellarMining(
        maxMineHp: {
          MiningSiteId.landingBasin: {landingRigDepositIndex: 1e9},
        },
      );
      final repository = CountingMiningSaveRepository(content: content);
      final platform = FakeStorageAlertPlatform();
      await pumpShell(
        tester,
        content: content,
        repository: repository,
        storageAlerts: StorageAlerts(platform: platform),
      );

      await staffLandingBasin(tester);
      expect(
        shellHandles(
          tester,
        ).controller.state.sites[MiningSiteId.landingBasin]!.commissioned,
        isFalse,
      );

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      await tester.pump();

      expect(platform.scheduleCount, 1);
      expect(platform.scheduledTitle, 'Landing Basin on Homeworld is full');
      expect(
        platform.scheduledAtUtc,
        _start.add(const Duration(seconds: 7200)),
      );

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
    });

    testWidgets('pausing without a producing site cancels the pending alert', (
      tester,
    ) async {
      final platform = FakeStorageAlertPlatform();
      await pumpShell(tester, storageAlerts: StorageAlerts(platform: platform));

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      await tester.pump();

      expect(platform.scheduleCount, 0);
      // Initialization plus the no-producer projection.
      expect(platform.cancelAllCount, 2);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
    });

    testWidgets(
      'pausing with production schedules the earliest unlocked-planet fill',
      (tester) async {
        final repository = CountingMiningSaveRepository();
        await repository.save(multiProducerState(_start));
        final platform = FakeStorageAlertPlatform();
        await pumpShell(
          tester,
          repository: repository,
          storageAlerts: StorageAlerts(platform: platform),
        );

        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        await tester.pump();
        await tester.pump();

        // Frozen Basin (Lunar Frontier) fills in 4800 s, before Landing
        // Basin (Homeworld) fills in 7200 s. The player is on Homeworld.
        expect(platform.scheduleCount, 1);
        expect(platform.cancelAllCount, 1);
        expect(
          platform.scheduledTitle,
          'Frozen Basin on Lunar Frontier is full',
        );
        expect(platform.scheduledBody, 'Sell its cargo to keep mining.');
        expect(
          platform.scheduledAtUtc,
          _start.add(const Duration(seconds: 4800)),
        );

        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pump();
      },
    );

    testWidgets('pausing arms the fill projected after a dry mine refills', (
      tester,
    ) async {
      final content = MiningContentRegistry.stellarMining(
        maxMineHp: {
          MiningSiteId.landingBasin: {landingRigDepositIndex: 1e9},
        },
      );
      final repository = CountingMiningSaveRepository(content: content);
      await repository.save(
        dryRefillingLandingState(
          _start,
          content: content,
          refillIn: const Duration(hours: 1),
        ),
      );
      final platform = FakeStorageAlertPlatform();
      await pumpShell(
        tester,
        content: content,
        repository: repository,
        storageAlerts: StorageAlerts(platform: platform),
      );
      expect(shellHandles(tester).controller.recoveredFromInvalidSave, isFalse);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      await tester.pump();

      // The mine is dry for one hour, then a T1 fills the weighted 900-unit
      // capacity in 7200 s: 10800 s after the saved checkpoint anchor.
      expect(platform.scheduleCount, 1);
      expect(platform.scheduledTitle, 'Landing Basin on Homeworld is full');
      expect(
        platform.scheduledAtUtc,
        _start.add(const Duration(hours: 1, seconds: 7200)),
      );

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
    });

    testWidgets('pausing with no fill inside the horizon cancels the alert', (
      tester,
    ) async {
      final content = MiningContentRegistry.stellarMining(
        maxMineHp: {
          MiningSiteId.landingBasin: {landingRigDepositIndex: 20},
        },
      );
      final repository = CountingMiningSaveRepository(content: content);
      await repository.save(
        dryRefillingLandingState(
          _start,
          content: content,
          refillIn: const Duration(hours: 1),
        ),
      );
      final platform = FakeStorageAlertPlatform();
      await pumpShell(
        tester,
        content: content,
        repository: repository,
        storageAlerts: StorageAlerts(platform: platform),
      );
      expect(shellHandles(tester).controller.recoveredFromInvalidSave, isFalse);
      final loaded = shellHandles(tester).controller.state;
      final definition = content.site(MiningSiteId.landingBasin);
      final dryIndex = definition.deposits.indexOf(
        uniqueAdjacentDeposit(
          deposits: definition.deposits,
          cell: landingRigCell,
        )!,
      );
      final landing = loaded.sites[MiningSiteId.landingBasin]!;
      expect(landing.rigPlacements, [
        MiningRigPlacement(tier: RigTier.t1, cell: landingRigCell),
      ]);
      expect(landing.mines[dryIndex].remainingHp, 0);
      expect(
        landing.mines[dryIndex].refillAtUtc,
        _start.add(const Duration(hours: 1)),
      );
      expect(nextStorageFull(content, loaded), isNull);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      await tester.pump();

      // A 20 HP mine with a T1 drains in 2 s, produces 0.25 unit per
      // two-hour cycle, and cannot fill 900 units inside the 24h horizon.
      expect(platform.scheduleCount, 0);
      expect(platform.cancelAllCount, 2);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
    });

    testWidgets('pausing four hours before the maximum instant arms its fill', (
      tester,
    ) async {
      final anchor = DateTime.fromMicrosecondsSinceEpoch(
        8640000000000000000,
        isUtc: true,
      ).subtract(const Duration(hours: 4));
      final repository = CountingMiningSaveRepository();
      await repository.save(unlimitedLandingState(anchor));
      final platform = FakeStorageAlertPlatform();
      await pumpShell(
        tester,
        content: unlimitedMiningContent,
        repository: repository,
        clock: TestClock(anchor),
        storageAlerts: StorageAlerts(platform: platform),
      );

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      await tester.pump();

      expect(platform.scheduleCount, 1);
      expect(platform.scheduledAtUtc, anchor.add(const Duration(hours: 2)));
      expect(tester.takeException(), isNull);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
    });

    testWidgets('disabled alerts skip the background forecast', (tester) async {
      SharedPreferences.setMockInitialValues({
        'notifications.storageFullEnabled': false,
      });
      final repository = CountingMiningSaveRepository();
      await repository.save(deployedLandingState(_start));
      final platform = FakeStorageAlertPlatform();
      await pumpShell(
        tester,
        repository: repository,
        clock: TestClock(_start),
        storageAlerts: StorageAlerts(platform: platform),
      );
      await tester.tap(find.byKey(const Key('site-card-landingBasin-enter')));
      await tester.pump();
      MiningSimulation.debugProjectionCount = 0;

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      await tester.pump();

      expect(MiningSimulation.debugProjectionCount, 0);
      expect(platform.scheduleCount, 0);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
    });

    testWidgets('disabled alerts still clear a stale alert when pausing', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({
        'notifications.storageFullEnabled': false,
      });
      final repository = CountingMiningSaveRepository();
      await repository.save(deployedLandingState(_start));
      // A previous run armed the alert, and this run's initialization cancel
      // fails once, so the stale request is still pending when the app pauses.
      final platform = FakeStorageAlertPlatform()
        ..pending = true
        ..failCancelCount = 1;
      await pumpShell(
        tester,
        repository: repository,
        clock: TestClock(_start),
        storageAlerts: StorageAlerts(platform: platform),
      );
      expect(platform.pending, isTrue);
      await tester.tap(find.byKey(const Key('site-card-landingBasin-enter')));
      await tester.pump();
      MiningSimulation.debugProjectionCount = 0;

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      await tester.pump();

      expect(platform.pending, isFalse);
      expect(platform.scheduleCount, 0);
      expect(MiningSimulation.debugProjectionCount, 0);
      expect(tester.takeException(), isNull);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
    });

    testWidgets('an unsupported platform skips the background forecast', (
      tester,
    ) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      try {
        final alerts = StorageAlerts();
        expect(alerts.supported, isFalse);
        final repository = CountingMiningSaveRepository();
        await repository.save(deployedLandingState(_start));
        await pumpShell(
          tester,
          repository: repository,
          clock: TestClock(_start),
          storageAlerts: alerts,
        );
        await tester.tap(find.byKey(const Key('site-card-landingBasin-enter')));
        await tester.pump();
        MiningSimulation.debugProjectionCount = 0;

        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        await tester.pump();
        await tester.pump();

        expect(MiningSimulation.debugProjectionCount, 0);

        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pump();
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });

    testWidgets('resuming cancels the scheduled alert', (tester) async {
      final repository = CountingMiningSaveRepository();
      await repository.save(unlimitedLandingState(_start));
      final platform = FakeStorageAlertPlatform();
      await pumpShell(
        tester,
        content: unlimitedMiningContent,
        repository: repository,
        storageAlerts: StorageAlerts(platform: platform),
      );

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      await tester.pump();
      expect(platform.scheduleCount, 1);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      await tester.pump();

      expect(platform.cancelAllCount, 2);
      expect(platform.scheduleCount, 1);
    });

    testWidgets('a checkpoint finishing after resume schedules nothing late', (
      tester,
    ) async {
      final repository = DelayedMiningSaveRepository();
      await repository.save(unlimitedLandingState(_start));
      final platform = FakeStorageAlertPlatform();
      await pumpShell(
        tester,
        content: unlimitedMiningContent,
        repository: repository,
        storageAlerts: StorageAlerts(platform: platform),
      );
      expect(
        nextStorageFull(
          unlimitedMiningContent,
          shellHandles(tester).controller.state,
        ),
        isNotNull,
      );

      repository.delayNextSave = true;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await repository.saveStarted.future;
      await tester.pump();

      // The app is back before the paused checkpoint's save lands.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();

      repository.allowSave.complete();
      await tester.pump();
      await tester.pump();

      expect(platform.scheduleCount, 0);
      expect(platform.cancelAllCount, 2);
    });

    testWidgets('one trip to the background schedules a single alert', (
      tester,
    ) async {
      final repository = CountingMiningSaveRepository();
      await repository.save(unlimitedLandingState(_start));
      final platform = FakeStorageAlertPlatform();
      await pumpShell(
        tester,
        content: unlimitedMiningContent,
        repository: repository,
        storageAlerts: StorageAlerts(platform: platform),
      );

      // Transient focus loss is not a background transition: no checkpoint,
      // no projection.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      expect(platform.scheduleCount, 0);
      expect(repository.saveCount, 1);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      await tester.pump();

      expect(platform.scheduleCount, 1);
      expect(platform.scheduledTitle, 'Landing Basin on Homeworld is full');
      expect(
        platform.scheduledAtUtc,
        _start.add(const Duration(seconds: 7200)),
      );
      expect(platform.cancelAllCount, 1);
      expect(repository.saveCount, 2);

      // Android reports paused then hidden on the same trip: the second
      // backgrounded event must not checkpoint and schedule again.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      await tester.pump();
      await tester.pump();
      expect(platform.scheduleCount, 1);
      expect(repository.saveCount, 2);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
    });

    testWidgets('an in-flight sale projects the alert from post-sale cargo', (
      tester,
    ) async {
      final repository = DelayedMiningSaveRepository();
      await repository.save(unlimitedLandingState(_start, cargo: 10));
      final platform = FakeStorageAlertPlatform();
      await pumpShell(
        tester,
        content: unlimitedMiningContent,
        repository: repository,
        storageAlerts: StorageAlerts(platform: platform),
      );

      repository.delayNextSave = true;
      await tester.tap(find.byKey(const Key('site-deck-sell')));
      await repository.saveStarted.future;
      await tester.pump();

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();

      repository.allowSave.complete();
      await tester.pump();
      await tester.pump();

      // Pre-sale cargo 10 projects full in 7180 s; the post-sale empty
      // storage anchors the full 7200 s window.
      expect(platform.scheduleCount, 1);
      expect(
        platform.scheduledAtUtc,
        _start.add(const Duration(seconds: 7200)),
      );

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
    });

    testWidgets('disposing the shell arms the alert from the latest state', (
      tester,
    ) async {
      final repository = CountingMiningSaveRepository();
      await repository.save(unlimitedLandingState(_start));
      final platform = FakeStorageAlertPlatform();
      await pumpShell(
        tester,
        content: unlimitedMiningContent,
        repository: repository,
        storageAlerts: StorageAlerts(platform: platform),
      );

      // Leaving the mining surface is a background-equivalent handoff:
      // the player may quit the app from the main menu, so dispose arms
      // the pending alert instead of abandoning it.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await tester.pump();

      expect(platform.scheduleCount, 1);
      expect(
        platform.scheduledAtUtc,
        _start.add(const Duration(seconds: 7200)),
      );
    });

    testWidgets(
      'disposing the shell with nothing to fill clears the pending alert',
      (tester) async {
        final platform = FakeStorageAlertPlatform();
        await pumpShell(
          tester,
          storageAlerts: StorageAlerts(platform: platform),
        );
        expect(platform.cancelAllCount, 1);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        await tester.pump();

        // Initialization cancels; the no-producer dispose projection cancels.
        expect(platform.cancelAllCount, 2);
        expect(platform.scheduleCount, 0);
      },
    );

    testWidgets('finishing initialization in the background arms the alert', (
      tester,
    ) async {
      final clock = TestClock(_start);
      final repository = CountingMiningSaveRepository();
      await repository.save(unlimitedLandingState(_start));
      final audio = DelayedAudioPrefsManager(
        backgroundMusicPlayer: FakeBackgroundMusicPlayer(),
        soundEffectPlayer: FakeBackgroundMusicPlayer(),
      );
      addTearDown(audio.dispose);
      final platform = FakeStorageAlertPlatform();
      await pumpShell(
        tester,
        content: unlimitedMiningContent,
        repository: repository,
        clock: clock,
        audioManager: audio,
        storageAlerts: StorageAlerts(platform: platform),
        pumpCycles: 1,
      );
      await audio.loadStarted.future;

      // The pause lands before the shell is initialized, so the paused
      // path ignores it and never checkpoints or schedules. Finishing
      // the load while still backgrounded must take that path itself —
      // no backgrounded lifecycle event can arrive to trigger it.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      audio.allowLoad.complete();
      await tester.pump();
      await tester.pump();
      await tester.pump();

      expect(repository.saveCount, 2);
      expect(platform.cancelAllCount, 1);
      expect(platform.scheduleCount, 1);
      expect(
        platform.scheduledAtUtc,
        _start.add(const Duration(seconds: 7200)),
      );

      // Resume behaves like any return from the background: the armed
      // alert is cancelled and the foreground timer starts.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      await tester.pump();
      expect(platform.cancelAllCount, 2);
      expect(platform.scheduleCount, 1);
    });

    testWidgets(
      'a disposed shell cannot rearm the alert after a shell reentry',
      (tester) async {
        final repository = DelayedMiningSaveRepository();
        await repository.save(unlimitedLandingState(_start));
        final firstPlatform = FakeStorageAlertPlatform();
        await pumpShell(
          tester,
          content: unlimitedMiningContent,
          repository: repository,
          clock: TestClock(_start),
          storageAlerts: StorageAlerts(platform: firstPlatform),
        );
        expect(firstPlatform.cancelAllCount, 1);
        expect(
          nextStorageFull(
            unlimitedMiningContent,
            shellHandles(tester).controller.state,
          ),
          isNotNull,
        );

        // Leaving mining stalls inside the dispose checkpoint's save...
        repository.delayNextSave = true;
        await tester.pumpWidget(const SizedBox.shrink());
        await repository.saveStarted.future;

        // ...while a reopened shell takes ownership and clears the pending
        // alert from its own, unserialized StorageAlerts queue.
        final secondPlatform = FakeStorageAlertPlatform();
        await pumpShell(
          tester,
          content: unlimitedMiningContent,
          repository: repository,
          clock: TestClock(_start),
          storageAlerts: StorageAlerts(platform: secondPlatform),
        );
        expect(
          nextStorageFull(
            unlimitedMiningContent,
            shellHandles(tester).controller.state,
          ),
          isNotNull,
        );

        repository.allowSave.complete();
        await tester.pump();
        await tester.pump();

        // The stale projection drops instead of rearming the shared
        // notification id after the new shell's cancellation.
        expect(firstPlatform.scheduleCount, 0);
        expect(firstPlatform.cancelAllCount, 1);
        expect(secondPlatform.cancelAllCount, 1);
      },
    );

    testWidgets(
      'a superseded shell finishing its load late cannot cancel the alert',
      (tester) async {
        final repository = CountingMiningSaveRepository();
        await repository.save(unlimitedLandingState(_start));
        final audio = DelayedAudioPrefsManager(
          backgroundMusicPlayer: FakeBackgroundMusicPlayer(),
          soundEffectPlayer: FakeBackgroundMusicPlayer(),
        );
        addTearDown(audio.dispose);
        final firstPlatform = FakeStorageAlertPlatform();
        await pumpShell(
          tester,
          content: unlimitedMiningContent,
          repository: repository,
          clock: TestClock(_start),
          audioManager: audio,
          storageAlerts: StorageAlerts(platform: firstPlatform),
          pumpCycles: 1,
        );
        await audio.loadStarted.future;

        // Leaving mining before initialization completes disposes the
        // first shell; the reopened shell takes ownership and arms the
        // shared alert from the same producing save.
        await tester.pumpWidget(const SizedBox.shrink());
        final secondPlatform = FakeStorageAlertPlatform();
        await pumpShell(
          tester,
          content: unlimitedMiningContent,
          repository: repository,
          clock: TestClock(_start),
          storageAlerts: StorageAlerts(platform: secondPlatform),
        );
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        await tester.pump();
        await tester.pump();
        expect(secondPlatform.scheduleCount, 1);

        // The first shell's delayed load now finishes. Its stale-alert
        // cancellation is gated on mounted ownership, so the live shell's
        // armed alert is the only write the shared id ever sees.
        audio.allowLoad.complete();
        await tester.pump();
        await tester.pump();
        await tester.pump();

        expect(firstPlatform.cancelAllCount, 0);
        expect(firstPlatform.scheduleCount, 0);

        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pump();
      },
    );

    testWidgets(
      'a schedule queued behind a slow request drops after a shell reentry',
      (tester) async {
        final repository = CountingMiningSaveRepository();
        await repository.save(unlimitedLandingState(_start));
        final firstPlatform = FakeStorageAlertPlatform();
        final firstAlerts = StorageAlerts(platform: firstPlatform);
        await pumpShell(
          tester,
          content: unlimitedMiningContent,
          repository: repository,
          clock: TestClock(_start),
          storageAlerts: firstAlerts,
        );
        expect(firstPlatform.cancelAllCount, 1);
        expect(
          nextStorageFull(
            unlimitedMiningContent,
            shellHandles(tester).controller.state,
          ),
          isNotNull,
        );

        // An OS permission prompt can outlive the shell: it holds the
        // first queue open while the dispose projection enqueues its
        // schedule behind it — still as the owner, since no shell has
        // reopened yet.
        firstPlatform.permissionGate = Completer<void>();
        unawaited(firstAlerts.requestPermission());
        await tester.pump();
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        await tester.pump();

        // The reopened shell claims ownership and clears the shared id on
        // its own unserialized queue before the queued schedule runs.
        final secondPlatform = FakeStorageAlertPlatform();
        await pumpShell(
          tester,
          content: unlimitedMiningContent,
          repository: repository,
          clock: TestClock(_start),
          storageAlerts: StorageAlerts(platform: secondPlatform),
        );
        expect(secondPlatform.cancelAllCount, 1);
        expect(
          nextStorageFull(
            unlimitedMiningContent,
            shellHandles(tester).controller.state,
          ),
          isNotNull,
        );

        firstPlatform.permissionGate!.complete();
        await tester.pump();
        await tester.pump();

        // The enqueued write rechecks ownership when it runs, so the
        // stale schedule drops instead of rearming the shared alert.
        expect(firstPlatform.scheduleCount, 0);
      },
    );

    testWidgets(
      'a reopened shell\'s cancel lands after an in-flight stale schedule',
      (tester) async {
        final repository = CountingMiningSaveRepository();
        await repository.save(unlimitedLandingState(_start));
        final eventLog = <String>[];
        final firstPlatform = FakeStorageAlertPlatform(
          eventLog: eventLog,
          name: 'A',
        );
        await pumpShell(
          tester,
          content: unlimitedMiningContent,
          repository: repository,
          clock: TestClock(_start),
          storageAlerts: StorageAlerts(platform: firstPlatform),
        );
        expect(firstPlatform.cancelAllCount, 1);

        // The pause projection reaches the platform and stalls inside it —
        // the same shape as scheduleAt awaiting plugin initialization.
        firstPlatform.scheduleGate = Completer<void>();
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        await tester.pump();
        await tester.pump();
        await tester.pump();
        expect(firstPlatform.scheduleCount, 1);

        // The player returns, then leaves mining while the schedule is
        // still in flight: the resumed cancel and the dispose projection
        // queue on the first shell's own chain behind it.
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pump();
        await tester.pump();
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        await tester.pump();

        // Reopening claims ownership and asks for the stale-alert cancel
        // from a separate StorageAlerts. On the shared write chain it must
        // run after the in-flight schedule rather than overtake it.
        final secondPlatform = FakeStorageAlertPlatform(
          eventLog: eventLog,
          name: 'B',
        );
        await pumpShell(
          tester,
          content: unlimitedMiningContent,
          repository: repository,
          clock: TestClock(_start),
          storageAlerts: StorageAlerts(platform: secondPlatform),
        );
        expect(secondPlatform.cancelAllCount, 0);

        firstPlatform.scheduleGate!.complete();
        await tester.pump();
        await tester.pump();
        await tester.pump();
        await tester.pump();

        // The in-flight write lands first and the new owner's cancel
        // follows, so the stale arm never lands last on the shared
        // notification id; every stale write queued behind it drops on
        // the lost lease.
        expect(firstPlatform.scheduleCount, 1);
        expect(firstPlatform.cancelAllCount, 1);
        expect(secondPlatform.scheduleCount, 0);
        expect(secondPlatform.cancelAllCount, 1);
        expect(eventLog, ['A cancel', 'A schedule', 'B cancel']);
      },
    );
  });

  /// The nearest enclosing route scope, the node a screen reader selects as
  /// the current route.
  SemanticsNode? routeScopeOf(SemanticsNode node) {
    for (
      SemanticsNode? current = node;
      current != null;
      current = current.parent
    ) {
      if (current.getSemanticsData().flagsCollection.scopesRoute) {
        return current;
      }
    }
    return null;
  }

  /// The announced route name: the first non-empty `namesRoute` label in
  /// depth-first paint order inside [scope], matching the engine's documented
  /// `scopesRoute` selection.
  SemanticsNode? announcedRouteName(SemanticsNode scope) {
    SemanticsNode? found;
    void search(SemanticsNode node) {
      if (found != null) return;
      final data = node.getSemanticsData();
      if (data.flagsCollection.namesRoute && data.label.isNotEmpty) {
        found = node;
        return;
      }
      node.visitChildren((child) {
        search(child);
        return found == null;
      });
    }

    search(scope);
    return found;
  }

  /// A mastery card route must announce the milestone title that the badge
  /// already presents as a heading, on both variants.
  void expectMilestoneRouteAnnouncement(
    WidgetTester tester, {
    required String title,
  }) {
    expect(find.byKey(const Key('planet-mastery-card')), findsOneWidget);
    expect(
      ModalRoute.of(
        tester.element(find.byKey(const Key('planet-mastery-card'))),
      ),
      isA<RawDialogRoute<void>>(),
      reason: 'the card is hosted by the real shell dialog route',
    );

    final titleNode = tester.getSemantics(find.text(title));
    final scope = routeScopeOf(titleNode);
    expect(scope, isNotNull, reason: 'the card sits inside a route scope');
    final routeName = announcedRouteName(scope!);
    expect(routeName, isNotNull, reason: 'the route announces a name');
    expect(routeName!.getSemanticsData().label, title);

    final titleData = titleNode.getSemanticsData();
    expect(titleData.flagsCollection.isHeader, isTrue);
    expect(titleData.label, title);
  }

  group('planet mastery feedback', () {
    testWidgets('nonfinal mastery shows the projected next-frontier gates', (
      tester,
    ) async {
      final repository = CountingMiningSaveRepository();
      await repository.save(nearHomeworldMasteryState(_start));
      await pumpShell(tester, repository: repository);

      await deployIntoMastery(
        tester,
        MiningSiteId.graniteCrater,
        _graniteCraterDeployCell,
      );

      expect(find.byKey(const Key('planet-mastery-card')), findsOneWidget);
      expect(find.text('PLANET MASTERED'), findsOneWidget);
      expect(
        tester
            .widget<Text>(find.byKey(const Key('planet-mastery-planet')))
            .data,
        'Homeworld',
      );
      expect(
        tester
            .widget<Text>(find.byKey(const Key('planet-mastery-successor')))
            .data,
        'NEXT · LUNAR FRONTIER',
      );
      expect(find.text('Rig deployed.'), findsNothing);
      expect(_resultPanel, findsNothing);

      final after = shellHandles(tester).controller.state;
      final requirements = StarMapView.from(
        state: after,
        content: MiningContentRegistry.stellarMining(),
      ).body(MiningPlanetId.lunarFrontier).requirements;
      expect(requirements, isNotEmpty);
      expect(requirements.any((gate) => gate.met), isTrue);
      expect(requirements.any((gate) => !gate.met), isTrue);
      expect(requirements.map((gate) => gate.kind), [
        StarMapRequirementKind.mastery,
        StarMapRequirementKind.surveying,
        StarMapRequirementKind.cash,
      ]);
      expect(requirements.first.masteryPlanetId, MiningPlanetId.homeworld);
      expect(requirements.first.have, 3);
      expect(requirements.first.need, 3);
      for (var i = 0; i < requirements.length; i++) {
        final gate = requirements[i];
        final displayLabel = switch (gate.kind) {
          StarMapRequirementKind.mastery => 'Homeworld mastered',
          StarMapRequirementKind.surveying => 'Surveying ${gate.need}',
          StarMapRequirementKind.cash => '${formatMiningCash(gate.need)} cash',
          StarMapRequirementKind.survey =>
            'Survey for ${formatMiningCash(gate.need)} cash',
        };
        final detail = switch (gate.kind) {
          StarMapRequirementKind.surveying => 'now LV ${gate.have}',
          StarMapRequirementKind.cash => formatMiningCash(gate.have),
          StarMapRequirementKind.survey ||
          StarMapRequirementKind.mastery => null,
        };
        final row = find.byKey(Key('planet-mastery-requirement-$i'));
        expect(row, findsOneWidget, reason: displayLabel);
        expect(
          find.descendant(of: row, matching: find.text(displayLabel)),
          findsOneWidget,
          reason: displayLabel,
        );
        if (i == 0) {
          expect(
            find.descendant(
              of: row,
              matching: find.text('Homeworld sites 3/3'),
            ),
            findsNothing,
          );
        }
        if (detail != null) {
          expect(
            find.descendant(of: row, matching: find.text('· $detail')),
            findsOneWidget,
            reason: displayLabel,
          );
        }
        if (gate.met) {
          expect(
            find.descendant(of: row, matching: find.byIcon(Icons.check)),
            findsOneWidget,
            reason: displayLabel,
          );
          expect(
            find.descendant(of: row, matching: find.byIcon(Icons.close)),
            findsNothing,
            reason: displayLabel,
          );
        } else {
          // The approved mockup marks unmet gates with a small hollow orange
          // circle instead of the previous orange cross.
          expect(
            find.descendant(of: row, matching: find.byIcon(Icons.close)),
            findsNothing,
            reason: displayLabel,
          );
          final indicator = find.descendant(
            of: row,
            matching: find.byKey(const Key('planet-mastery-gate-unmet')),
          );
          expect(indicator, findsOneWidget, reason: displayLabel);
          final decoration =
              tester.widget<Container>(indicator).decoration! as BoxDecoration;
          expect(decoration.shape, BoxShape.circle, reason: displayLabel);
          expect(
            (decoration.border! as Border).top.color,
            MiningTheme.gate,
            reason: displayLabel,
          );
          final indicatorRect = tester.getRect(indicator);
          expect(
            indicatorRect.width,
            lessThanOrEqualTo(12),
            reason: displayLabel,
          );
          expect(
            indicatorRect.height,
            lessThanOrEqualTo(12),
            reason: displayLabel,
          );
        }
        expect(
          find.bySemanticsLabel(
            RegExp(
              '^${RegExp.escape(displayLabel)}, '
              '${gate.met ? 'satisfied' : 'required'}',
            ),
          ),
          findsOneWidget,
        );
      }

      await tester.ensureVisible(
        find.byKey(const Key('planet-mastery-continue')),
      );
      await tester.pump();
      await tester.tap(find.byKey(const Key('planet-mastery-continue')));
      await pumpSheet(tester);

      expect(find.byKey(const Key('planet-mastery-card')), findsNothing);
      expect(find.byKey(const Key('mine-site-screen')), findsOneWidget);
      expect(find.byKey(const Key('star-map-screen')), findsNothing);
      expect(find.text('Rig deployed.'), findsNothing);
    });

    testWidgets('mastery card text uses the production default text style', (
      tester,
    ) async {
      final repository = CountingMiningSaveRepository();
      await repository.save(nearHomeworldMasteryState(_start));
      await pumpShell(tester, repository: repository);

      await deployIntoMastery(
        tester,
        MiningSiteId.graniteCrater,
        _graniteCraterDeployCell,
      );

      for (final (finder, fontFamily) in [
        (find.text('All 3 sites commissioned'), 'IBM Plex Mono'),
        // The mockup's gate rows use the geometric display face.
        (find.text('Homeworld mastered'), 'Orbitron'),
      ]) {
        final richText = tester.widget<RichText>(
          find.descendant(of: finder, matching: find.byType(RichText)),
        );
        final style = richText.text.style!;
        expect(
          style.decoration ?? TextDecoration.none,
          TextDecoration.none,
          reason: 'the dialog must not inherit the fallback underline',
        );
        expect(
          style.decorationStyle,
          isNot(TextDecorationStyle.double),
          reason: 'the dialog must not inherit the yellow double underline',
        );
        expect(style.decorationColor, isNot(const Color(0xFFFFFF00)));
        expect(style.fontFamily, fontFamily);
        expect(style.fontSize, 12);
        expect(richText.textScaler.scale(12), 12);
      }
    });

    testWidgets('taps above the floating mastery art reach the barrier', (
      tester,
    ) async {
      final repository = CountingMiningSaveRepository();
      await repository.save(nearHomeworldMasteryState(_start));
      await pumpShell(
        tester,
        repository: repository,
        viewport: const Size(390, 844),
        theme: ThemeData(brightness: Brightness.dark, fontFamily: 'Orbitron'),
        useViewSafeArea: true,
        safeArea: const EdgeInsets.only(top: 24, bottom: 24),
      );

      await deployIntoMastery(
        tester,
        MiningSiteId.graniteCrater,
        _graniteCraterDeployCell,
      );

      final card = tester.getRect(find.byKey(const Key('planet-mastery-card')));
      expect(
        card.top,
        greaterThan(0),
        reason: 'the sheet must be bounded around the floating card',
      );
      expect(card.height, lessThan(844));
      await tester.tapAt(Offset(195, card.top - 20));
      await pumpSheet(tester);

      expect(find.byKey(const Key('planet-mastery-card')), findsNothing);
      expect(find.byKey(const Key('mine-site-screen')), findsOneWidget);
    });

    testWidgets('taps beside the floating mastery card reach the barrier', (
      tester,
    ) async {
      final repository = CountingMiningSaveRepository();
      await repository.save(nearHomeworldMasteryState(_start));
      await pumpShell(
        tester,
        repository: repository,
        viewport: const Size(390, 844),
        theme: ThemeData(brightness: Brightness.dark, fontFamily: 'Orbitron'),
        useViewSafeArea: true,
        safeArea: const EdgeInsets.only(top: 24, bottom: 24),
      );

      await deployIntoMastery(
        tester,
        MiningSiteId.graniteCrater,
        _graniteCraterDeployCell,
      );

      final card = tester.getRect(find.byKey(const Key('planet-mastery-card')));
      await tester.tapAt(Offset(8, card.center.dy));
      await pumpSheet(tester);

      expect(find.byKey(const Key('planet-mastery-card')), findsNothing);
      expect(find.byKey(const Key('mine-site-screen')), findsOneWidget);
    });

    for (final (edge, atTop) in const [('upper', true), ('lower', false)]) {
      testWidgets('mastery close dismisses from the $edge edge of its circle', (
        tester,
      ) async {
        final repository = CountingMiningSaveRepository();
        await repository.save(nearHomeworldMasteryState(_start));
        await pumpShell(
          tester,
          repository: repository,
          viewport: const Size(390, 844),
          theme: ThemeData(brightness: Brightness.dark, fontFamily: 'Orbitron'),
          useViewSafeArea: true,
          safeArea: const EdgeInsets.only(top: 24, bottom: 24),
        );

        await deployIntoMastery(
          tester,
          MiningSiteId.graniteCrater,
          _graniteCraterDeployCell,
        );

        final close = find.bySemanticsLabel('Close PLANET MASTERED');
        expect(close, findsOneWidget);
        final rect = tester.getRect(close);
        final point = atTop
            ? Offset(rect.center.dx, rect.top + 4)
            : Offset(rect.center.dx, rect.bottom - 4);
        await tester.tapAt(point);
        await pumpSheet(tester);

        expect(
          find.byKey(const Key('planet-mastery-card')),
          findsNothing,
          reason: 'the $edge close point $point must be hit-testable',
        );
        expect(find.byKey(const Key('mine-site-screen')), findsOneWidget);
      });
    }

    testWidgets('mastery close is reachable by Tab and activates with Enter', (
      tester,
    ) async {
      final repository = CountingMiningSaveRepository();
      await repository.save(nearHomeworldMasteryState(_start));
      await pumpShell(
        tester,
        repository: repository,
        viewport: const Size(390, 844),
        theme: ThemeData(brightness: Brightness.dark, fontFamily: 'Orbitron'),
        useViewSafeArea: true,
        safeArea: const EdgeInsets.only(top: 24, bottom: 24),
      );

      await deployIntoMastery(
        tester,
        MiningSiteId.graniteCrater,
        _graniteCraterDeployCell,
      );

      final close = find.bySemanticsLabel('Close PLANET MASTERED');
      expect(close, findsOneWidget);
      var focused = false;
      for (var tab = 0; tab < 6 && !focused; tab++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        final focusedContext = FocusManager.instance.primaryFocus?.context;
        focused =
            focusedContext != null &&
            find
                .descendant(
                  of: close,
                  matching: find.byElementPredicate(
                    (element) => element == focusedContext,
                  ),
                )
                .evaluate()
                .isNotEmpty;
      }
      expect(focused, isTrue, reason: 'Tab traversal must reach the close');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      await pumpSheet(tester);
      expect(find.byKey(const Key('planet-mastery-card')), findsNothing);
      expect(find.byKey(const Key('mine-site-screen')), findsOneWidget);
    });

    testWidgets('Open Map dismisses the mastery card before navigating', (
      tester,
    ) async {
      final repository = CountingMiningSaveRepository();
      await repository.save(nearHomeworldMasteryState(_start));
      await pumpShell(tester, repository: repository);

      await deployIntoMastery(
        tester,
        MiningSiteId.graniteCrater,
        _graniteCraterDeployCell,
      );
      await tester.ensureVisible(
        find.byKey(const Key('planet-mastery-open-map')),
      );
      await tester.pump();
      await tester.tap(find.byKey(const Key('planet-mastery-open-map')));
      await pumpSheet(tester);

      expect(find.byKey(const Key('planet-mastery-card')), findsNothing);
      expect(find.byKey(const Key('star-map-screen')), findsOneWidget);
    });

    testWidgets('unsurveyed successor mastery shows its survey gate and opens '
        'the Star map', (tester) async {
      final repository = CountingMiningSaveRepository();
      await repository.save(
        nearHomeworldMasteryState(_start, surveyedPlanets: const {}),
      );
      await pumpShell(tester, repository: repository);

      await deployIntoMastery(
        tester,
        MiningSiteId.graniteCrater,
        _graniteCraterDeployCell,
      );

      expect(find.text('Survey for 10,000 cash'), findsOneWidget);
      expect(
        find.byKey(const Key('planet-mastery-requirement-1')),
        findsNothing,
      );

      await tester.ensureVisible(
        find.byKey(const Key('planet-mastery-open-map')),
      );
      await tester.pump();
      await tester.tap(find.byKey(const Key('planet-mastery-open-map')));
      await pumpSheet(tester);

      expect(find.byKey(const Key('planet-mastery-card')), findsNothing);
      expect(find.byKey(const Key('star-map-screen')), findsOneWidget);
    });

    testWidgets('failed mastery persistence never shows the mastery card', (
      tester,
    ) async {
      final repository = DelayedMiningSaveRepository();
      await repository.save(nearHomeworldMasteryState(_start));
      await pumpShell(tester, repository: repository);

      final enter = find.byKey(const Key('site-card-graniteCrater-enter'));
      await tester.ensureVisible(enter);
      await tester.pump();
      await tester.tap(enter);
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey<String>('b1')));
      await tester.pump();
      repository.delayNextSave = true;
      await tapGridCell(tester, _graniteCraterDeployCell);
      await tester.pump();
      repository.allowSave.completeError(StateError('save failed'));
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.byKey(const Key('planet-mastery-card')), findsNothing);
      expect(find.text('Action failed.'), findsOneWidget);
      expect(
        shellHandles(
          tester,
        ).controller.state.sites[MiningSiteId.graniteCrater]!.commissioned,
        isFalse,
      );
    });

    testWidgets(
      'final mastery pays once and relays Relaunch through the card',
      (tester) async {
        final repository = CountingMiningSaveRepository();
        await repository.save(nearFinalPlanetMasteryState(_start));
        await pumpShell(tester, repository: repository);

        await deployIntoMastery(
          tester,
          MiningSiteId.osmiumCaldera,
          _osmiumDeployCell,
        );

        final controller = shellHandles(tester).controller;
        final reward = MiningContentRegistry.stellarMining()
            .planet(MiningPlanetId.ioFrontier)
            .masteryRewardCash;
        expect(controller.state.cash, 1_000_000 + reward);
        expect(find.byKey(const Key('planet-mastery-card')), findsOneWidget);
        expect(find.text('FINAL PLANET MASTERED'), findsOneWidget);
        expect(
          tester
              .widget<Text>(find.byKey(const Key('planet-mastery-reward')))
              .data,
          '+${formatMiningCash(reward)}',
        );
        expect(find.textContaining('Io mastered'), findsNothing);

        await tester.ensureVisible(
          find.byKey(const Key('planet-mastery-relaunch')),
        );
        await tester.pump();
        await tester.tap(find.byKey(const Key('planet-mastery-relaunch')));
        await pumpSheet(tester);

        expect(find.byKey(const Key('planet-mastery-card')), findsNothing);
        expect(find.byKey(const Key('mining-relaunch-sheet')), findsOneWidget);

        await tester.tap(find.byKey(const Key('relaunch-cancel')));
        await pumpSheet(tester);
        expect(controller.state.relaunchCount, 0);
        expect(controller.state.cash, 1_000_000 + reward);
        expect(
          controller.state.sites[MiningSiteId.osmiumCaldera]!.commissioned,
          isTrue,
        );

        // Recall and redeploy after mastery: no second reward, no second card.
        await tapGridCell(tester, _osmiumDeployCell);
        await tester.pump(const Duration(milliseconds: 400));
        expect(
          controller.state.sites[MiningSiteId.osmiumCaldera]!.rigPlacements,
          isEmpty,
        );
        await tester.tap(find.byKey(const ValueKey<String>('b2')));
        await tester.pump();
        await tapGridCell(tester, _osmiumDeployCell);
        await tester.pump(const Duration(milliseconds: 400));
        expect(find.byKey(const Key('planet-mastery-card')), findsNothing);
        expect(controller.state.cash, 1_000_000 + reward);

        // Confirm still follows the existing relaunch reset path.
        await tester.tap(find.byKey(const Key('mining-nav-starMap')));
        await tester.pump();
        final relaunchAction = find.byKey(
          const Key('star-map-relaunch-action'),
        );
        await tester.ensureVisible(relaunchAction);
        await tester.pump();
        await tester.tap(relaunchAction);
        await pumpSheet(tester);
        await tester.tap(find.byKey(const Key('relaunch-confirm')));
        await pumpSheet(tester);

        expect(controller.state.relaunchCount, 1);
        expect(controller.state.cash, 100);
        expect(
          controller.state.sites[MiningSiteId.osmiumCaldera]!.commissioned,
          isFalse,
        );
        expect(find.byKey(const Key('site-deck-scroll')), findsOneWidget);
      },
    );

    testWidgets(
      'final mastery after a relaunch projects the next run multiplier',
      (tester) async {
        final repository = CountingMiningSaveRepository();
        await repository.save(
          nearFinalPlanetMasteryState(_start).copyWith(relaunchCount: 1),
        );
        await pumpShell(tester, repository: repository);

        await deployIntoMastery(
          tester,
          MiningSiteId.osmiumCaldera,
          _osmiumDeployCell,
        );

        expect(
          tester
              .widget<Text>(find.byKey(const Key('planet-mastery-multiplier')))
              .data,
          contains('×2'),
        );
      },
    );

    testWidgets('reduced motion removes sheet transitions through relaunch', (
      tester,
    ) async {
      final repository = CountingMiningSaveRepository();
      await repository.save(nearFinalPlanetMasteryState(_start));
      await pumpShell(tester, repository: repository, disableAnimations: true);

      shellHandles(tester).openTechnology();
      await tester.pump();
      final technologyRoute = ModalRoute.of(
        tester.element(find.byKey(const Key('mining-technology-sheet'))),
      );
      expect(technologyRoute!.transitionDuration, Duration.zero);
      expect(technologyRoute.reverseTransitionDuration, Duration.zero);
      await tester.tap(find.bySemanticsLabel('Close Technology'));
      await tester.pump();

      await deployIntoMastery(
        tester,
        MiningSiteId.osmiumCaldera,
        _osmiumDeployCell,
      );
      expect(find.byKey(const Key('planet-mastery-card')), findsOneWidget);
      final cardRoute = ModalRoute.of(
        tester.element(find.byKey(const Key('planet-mastery-card'))),
      );
      expect(cardRoute!.transitionDuration, Duration.zero);
      expect(cardRoute.reverseTransitionDuration, Duration.zero);

      await tester.ensureVisible(
        find.byKey(const Key('planet-mastery-relaunch')),
      );
      await tester.pump();
      await tester.tap(find.byKey(const Key('planet-mastery-relaunch')));
      await tester.pump();
      expect(find.byKey(const Key('planet-mastery-card')), findsNothing);
      final relaunchRoute = ModalRoute.of(
        tester.element(find.byKey(const Key('mining-relaunch-sheet'))),
      );
      expect(relaunchRoute!.transitionDuration, Duration.zero);
      expect(relaunchRoute.reverseTransitionDuration, Duration.zero);

      await tester.tap(find.byKey(const Key('relaunch-cancel')));
      await tester.pump();
      expect(find.byKey(const Key('mining-relaunch-sheet')), findsNothing);
    });

    testWidgets('mastery title is announced as a heading', (tester) async {
      final handle = tester.ensureSemantics();
      final repository = CountingMiningSaveRepository();
      await repository.save(nearHomeworldMasteryState(_start));
      await pumpShell(tester, repository: repository);

      await deployIntoMastery(
        tester,
        MiningSiteId.graniteCrater,
        _graniteCraterDeployCell,
      );

      expect(find.byKey(const Key('planet-mastery-card')), findsOneWidget);
      expect(
        tester
            .getSemantics(find.text('PLANET MASTERED'))
            .getSemanticsData()
            .flagsCollection
            .isHeader,
        isTrue,
      );
      handle.dispose();
    });

    testWidgets('nonfinal mastery route announces the milestone title', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      final repository = CountingMiningSaveRepository();
      await repository.save(nearHomeworldMasteryState(_start));
      await pumpShell(tester, repository: repository);

      await deployIntoMastery(
        tester,
        MiningSiteId.graniteCrater,
        _graniteCraterDeployCell,
      );

      expectMilestoneRouteAnnouncement(tester, title: 'PLANET MASTERED');
      handle.dispose();
    });

    testWidgets('final mastery route announces the milestone title', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      final repository = CountingMiningSaveRepository();
      await repository.save(nearFinalPlanetMasteryState(_start));
      await pumpShell(tester, repository: repository);

      await deployIntoMastery(
        tester,
        MiningSiteId.osmiumCaldera,
        _osmiumDeployCell,
      );

      expectMilestoneRouteAnnouncement(tester, title: 'FINAL PLANET MASTERED');
      handle.dispose();
    });

    testWidgets('Open Map unwinds a sheet opened while mastery was saving', (
      tester,
    ) async {
      final repository = DelayedMiningSaveRepository();
      await repository.save(nearHomeworldMasteryState(_start));
      await pumpShell(tester, repository: repository);

      final enter = find.byKey(const Key('site-card-graniteCrater-enter'));
      await tester.ensureVisible(enter);
      await tester.pump();
      await tester.tap(enter);
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey<String>('b1')));
      await tester.pump();
      repository.delayNextSave = true;
      await tapGridCell(tester, _graniteCraterDeployCell);
      await tester.pump();
      await repository.saveStarted.future;

      // The player opens Technology while the mastering deploy persists.
      shellHandles(tester).openTechnology();
      await pumpSheet(tester);
      expect(find.byKey(const Key('mining-technology-sheet')), findsOneWidget);

      repository.allowSave.complete();
      await tester.pump();
      await pumpSheet(tester);
      expect(find.byKey(const Key('planet-mastery-card')), findsOneWidget);
      expect(find.byKey(const Key('mining-technology-sheet')), findsOneWidget);
      expect(find.byKey(const Key('mining-sheet-body')), findsOneWidget);
      expect(
        find.byKey(const Key('mining-sheet-pinned-footer')),
        findsOneWidget,
      );
      expect(find.byKey(const Key('planet-mastery-body')), findsOneWidget);
      expect(
        find.byKey(const Key('planet-mastery-pinned-footer')),
        findsOneWidget,
      );

      await tester.ensureVisible(
        find.byKey(const Key('planet-mastery-open-map')),
      );
      await tester.pump();
      await tester.tap(find.byKey(const Key('planet-mastery-open-map')));
      await pumpSheet(tester);

      expect(find.byKey(const Key('planet-mastery-card')), findsNothing);
      expect(find.byKey(const Key('mining-technology-sheet')), findsNothing);
      expect(find.byKey(const Key('star-map-screen')), findsOneWidget);
      final shellRoute = ModalRoute.of(
        tester.element(find.byKey(const Key('star-map-screen'))),
      );
      expect(shellRoute!.isCurrent, isTrue);
    });

    testWidgets(
      'Relaunch unwinds a sheet opened while final mastery was saving',
      (tester) async {
        final repository = DelayedMiningSaveRepository();
        await repository.save(nearFinalPlanetMasteryState(_start));
        await pumpShell(tester, repository: repository);

        final enter = find.byKey(const Key('site-card-osmiumCaldera-enter'));
        await tester.ensureVisible(enter);
        await tester.pump();
        await tester.tap(enter);
        await tester.pump();
        await tester.tap(find.byKey(const ValueKey<String>('b1')));
        await tester.pump();
        repository.delayNextSave = true;
        await tapGridCell(tester, _osmiumDeployCell);
        await tester.pump();
        await repository.saveStarted.future;

        // The player opens Settings while the mastering deploy persists.
        shellHandles(tester).openSettings();
        await pumpSheet(tester);
        expect(find.byKey(const Key('mining-settings-sheet')), findsOneWidget);

        repository.allowSave.complete();
        await tester.pump();
        await pumpSheet(tester);
        expect(find.byKey(const Key('planet-mastery-card')), findsOneWidget);
        expect(find.byKey(const Key('mining-settings-sheet')), findsOneWidget);

        await tester.ensureVisible(
          find.byKey(const Key('planet-mastery-relaunch')),
        );
        await tester.pump();
        await tester.tap(find.byKey(const Key('planet-mastery-relaunch')));
        await pumpSheet(tester);

        expect(find.byKey(const Key('planet-mastery-card')), findsNothing);
        expect(find.byKey(const Key('mining-settings-sheet')), findsNothing);
        expect(find.byKey(const Key('mining-relaunch-sheet')), findsOneWidget);

        await tester.tap(find.byKey(const Key('relaunch-confirm')));
        await pumpSheet(tester);

        expect(find.byKey(const Key('mining-relaunch-sheet')), findsNothing);
        expect(find.byKey(const Key('mining-settings-sheet')), findsNothing);
        expect(find.byKey(const Key('site-deck-scroll')), findsOneWidget);
        expect(
          shellHandles(tester).controller.state.relaunchCount,
          1,
          reason: 'confirmation still resets the run once',
        );
      },
    );
  });

  group('site deck projection callsites', () {
    setUp(() => MiningSimulation.debugProjectionCount = 0);

    Future<void> pumpDeployedShell(
      WidgetTester tester, {
      TestClock? clock,
      Size viewport = miningShellTestViewport,
    }) async {
      final repository = CountingMiningSaveRepository();
      await repository.save(deployedLandingState(_start));
      await pumpShell(
        tester,
        repository: repository,
        clock: clock,
        viewport: viewport,
      );
    }

    MiningSheetScene scene(WidgetTester tester) =>
        tester.widget<MiningSheetScene>(find.byType(MiningSheetScene));

    /// Pops a covered sheet, checks a mid-exit frame before settling, and
    /// returns the deck to view. The deck must not forecast until the route's
    /// exit animation has actually finished.
    Future<void> dismissCoveredSheet(
      WidgetTester tester, {
      required Finder sheet,
      required String closeLabel,
    }) async {
      MiningSimulation.debugProjectionCount = 0;
      await tester.tap(find.bySemanticsLabel(closeLabel));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(sheet, findsOneWidget);
      expect(
        MiningSimulation.debugProjectionCount,
        0,
        reason: 'the covered deck must not forecast during the exit animation',
      );

      await pumpSheet(tester);
      expect(sheet, findsNothing);
      expect(find.byKey(const Key('site-deck-scroll')), findsOneWidget);
    }

    /// Opens a scene sheet from the staffed Site Deck, ticks once under it,
    /// then dismisses and asserts projections resume on the next deck tick.
    Future<void> expectCoveredDeck(
      WidgetTester tester,
      TestClock clock, {
      required void Function() open,
      required Finder sheet,
      required String closeLabel,
    }) async {
      MiningSimulation.debugProjectionCount = 0;
      open();
      await pumpSheet(tester);

      expect(sheet, findsOneWidget);
      expect(MiningSimulation.debugProjectionCount, 0);
      final cargoBefore = scene(tester).cargo;

      await pumpMiningTick(tester, clock);
      await tester.pump();

      expect(MiningSimulation.debugProjectionCount, 0);
      expect(
        shellHandles(
          tester,
        ).controller.state.sites[MiningSiteId.landingBasin]!.storedAmount,
        greaterThan(0),
      );
      expect(scene(tester).cargo, greaterThan(cargoBefore));

      await dismissCoveredSheet(tester, sheet: sheet, closeLabel: closeLabel);

      MiningSimulation.debugProjectionCount = 0;
      await pumpMiningTick(tester, clock);
      await tester.pump();
      expect(MiningSimulation.debugProjectionCount, greaterThan(0));
    }

    Future<void> openMineSite(WidgetTester tester) async {
      final enter = find.byKey(const Key('site-card-landingBasin-enter'));
      await tester.ensureVisible(enter);
      await tester.pump();
      MiningSimulation.debugProjectionCount = 0;
      await tester.tap(enter);
      await tester.pump();
    }

    testWidgets('Site Deck cards still project on a foreground refresh', (
      tester,
    ) async {
      final clock = TestClock(_start);
      await pumpDeployedShell(tester, clock: clock);

      MiningSimulation.debugProjectionCount = 0;
      await pumpMiningTick(tester, clock);
      await tester.pump();

      expect(MiningSimulation.debugProjectionCount, greaterThan(0));
    });

    testWidgets('Mine Site never projects the hidden deck', (tester) async {
      final clock = TestClock(_start);
      await pumpDeployedShell(tester, clock: clock);
      await openMineSite(tester);

      expect(find.byKey(const Key('mine-site-screen')), findsOneWidget);
      expect(MiningSimulation.debugProjectionCount, 0);

      await pumpMiningTick(tester, clock);
      await tester.pump();

      expect(MiningSimulation.debugProjectionCount, 0);
    });

    testWidgets('Star map never projects the hidden deck', (tester) async {
      final clock = TestClock(_start);
      await pumpDeployedShell(tester, clock: clock);

      MiningSimulation.debugProjectionCount = 0;
      await tester.tap(find.byKey(const Key('mining-nav-starMap')));
      await tester.pump();

      expect(find.byKey(const Key('star-map-screen')), findsOneWidget);
      expect(MiningSimulation.debugProjectionCount, 0);

      await pumpMiningTick(tester, clock);
      await tester.pump();

      expect(MiningSimulation.debugProjectionCount, 0);
    });

    testWidgets('a sheet opened over Mine Site never projects', (tester) async {
      final clock = TestClock(_start);
      await pumpDeployedShell(tester, clock: clock);
      await openMineSite(tester);

      MiningSimulation.debugProjectionCount = 0;
      shellHandles(tester).openSettings();
      await pumpSheet(tester);

      expect(find.byKey(const Key('mining-settings-sheet')), findsOneWidget);
      expect(MiningSimulation.debugProjectionCount, 0);

      await pumpMiningTick(tester, clock);
      await tester.pump();

      expect(MiningSimulation.debugProjectionCount, 0);
    });

    testWidgets(
      'Settings over the deck suppresses projections until dismissal',
      (tester) async {
        final clock = TestClock(_start);
        await pumpDeployedShell(tester, clock: clock);

        await expectCoveredDeck(
          tester,
          clock,
          open: () => shellHandles(tester).openSettings(),
          sheet: find.byKey(const Key('mining-settings-sheet')),
          closeLabel: 'Close Settings',
        );
      },
    );

    testWidgets(
      'Technology over the deck suppresses projections until dismissal',
      (tester) async {
        final clock = TestClock(_start);
        await pumpDeployedShell(tester, clock: clock);

        await expectCoveredDeck(
          tester,
          clock,
          open: () => shellHandles(tester).openTechnology(),
          sheet: find.byKey(const Key('mining-technology-sheet')),
          closeLabel: 'Close Technology',
        );
      },
    );

    testWidgets(
      'a background round trip under the deck sheet keeps it suppressed',
      (tester) async {
        final clock = TestClock(_start);
        await pumpDeployedShell(tester, clock: clock);

        MiningSimulation.debugProjectionCount = 0;
        shellHandles(tester).openSettings();
        await pumpSheet(tester);
        expect(MiningSimulation.debugProjectionCount, 0);

        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        await tester.pump();
        await tester.pump();
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pump();
        await tester.pump();
        expect(find.byKey(const Key('mining-settings-sheet')), findsOneWidget);

        MiningSimulation.debugProjectionCount = 0;
        await pumpMiningTick(tester, clock);
        await tester.pump();

        expect(MiningSimulation.debugProjectionCount, 0);

        await dismissCoveredSheet(
          tester,
          sheet: find.byKey(const Key('mining-settings-sheet')),
          closeLabel: 'Close Settings',
        );

        MiningSimulation.debugProjectionCount = 0;
        await pumpMiningTick(tester, clock);
        await tester.pump();
        expect(MiningSimulation.debugProjectionCount, greaterThan(0));
      },
    );

    testWidgets('switching sheets over the deck keeps projections suppressed', (
      tester,
    ) async {
      final clock = TestClock(_start);
      await pumpDeployedShell(
        tester,
        clock: clock,
        viewport: const Size(874, 402),
      );

      MiningSimulation.debugProjectionCount = 0;
      shellHandles(tester).openSettings();
      await pumpSheet(tester);
      expect(find.byKey(const Key('mining-settings-sheet')), findsOneWidget);
      expect(MiningSimulation.debugProjectionCount, 0);

      // The sheet's own navigation pops Settings and opens Technology while
      // the first route is still transitioning out.
      final technologyNav = find.descendant(
        of: find.byType(MiningSheetScene),
        matching: find.byKey(const Key('mining-nav-technology')),
      );
      await tester.tap(technologyNav);
      await pumpSheet(tester);

      expect(find.byKey(const Key('mining-settings-sheet')), findsNothing);
      expect(find.byKey(const Key('mining-technology-sheet')), findsOneWidget);
      expect(MiningSimulation.debugProjectionCount, 0);

      await pumpMiningTick(tester, clock);
      await tester.pump();
      expect(MiningSimulation.debugProjectionCount, 0);

      await dismissCoveredSheet(
        tester,
        sheet: find.byKey(const Key('mining-technology-sheet')),
        closeLabel: 'Close Technology',
      );

      MiningSimulation.debugProjectionCount = 0;
      await pumpMiningTick(tester, clock);
      await tester.pump();
      expect(MiningSimulation.debugProjectionCount, greaterThan(0));
    });
  });

  group('rig drag intents', () {
    testWidgets('a bay drag deploys at the pointer cell while a tap still '
        'selects', (tester) async {
      final repository = CountingMiningSaveRepository();
      await repository.save(MiningSave.initial(nowUtc: _start));
      await pumpShell(tester, repository: repository);
      await _enterLanding(tester);

      // Tapping the occupied bay remains the selection toggle.
      await _selectBay(tester, DockBayId.b1);
      expect(_dragMineSite(tester).fleetDock.selectedBayId, DockBayId.b1);
      await _selectBay(tester, DockBayId.b1);
      expect(_dragMineSite(tester).fleetDock.selectedBayId, isNull);

      final target = await _revealGridCell(tester, _freeLandingDeployCell);
      final saves = repository.saveCount;
      final gesture = await tester.startGesture(
        tester.getCenter(find.byKey(const ValueKey<String>('b1'))),
        pointer: 91,
      );
      await tester.pump();
      await gesture.moveBy(const Offset(-8, -40));
      await tester.pump();
      await gesture.moveTo(target);
      await tester.pump();
      expect(
        find.byKey(const Key('mining-rig-drag-ghost')),
        findsOneWidget,
        reason: 'the tier ghost follows the pointer',
      );
      expect(
        find.byWidgetPredicate(
          (widget) => widget is Opacity && (widget.opacity - .35).abs() < .001,
        ),
        findsWidgets,
        reason: 'the dock source dims while its ghost is out',
      );
      expect(
        find.ancestor(
          of: find.byKey(const Key('mining-rig-drag-ghost')),
          matching: find.byType(ExcludeSemantics),
        ),
        findsWidgets,
        reason: 'the ghost stays out of the semantics tree',
      );
      expect(_dragMineSite(tester).dragSource, isNotNull);
      await gesture.up();
      await tester.pump(const Duration(milliseconds: 300));

      final state = shellHandles(tester).controller.state;
      expect(repository.saveCount, saves + 1);
      expect(state.docks[MiningPlanetId.homeworld]![DockBayId.b1], isNull);
      expect(state.sites[MiningSiteId.landingBasin]!.rigPlacements, [
        MiningRigPlacement(tier: RigTier.t1, cell: _freeLandingDeployCell),
      ]);
      expect(_dragMineSite(tester).dragSource, isNull);
      expect(find.text('Rig deployed.'), findsOneWidget);
    });

    testWidgets('a dock drag keeps one avatar offset over the dock and the '
        'map', (tester) async {
      final repository = CountingMiningSaveRepository();
      await repository.save(MiningSave.initial(nowUtc: _start));
      await pumpShell(tester, repository: repository);
      await _enterLanding(tester);

      final target = await _revealGridCell(tester, _freeLandingDeployCell);
      final gesture = await tester.startGesture(
        tester.getCenter(find.byKey(const ValueKey<String>('b1'))),
        pointer: 95,
      );
      await tester.pump();
      await gesture.moveBy(const Offset(-8, -40));
      await tester.pump();

      Offset avatarOffsetFrom(Offset pointer) {
        final art = find.descendant(
          of: find.byKey(const Key('mining-rig-drag-ghost')),
          matching: find.byType(Image),
        );
        return tester.getCenter(art) - pointer;
      }

      // Over the dock's own empty bay, then over the map.
      final overDock = tester.getCenter(
        find.byKey(const ValueKey<String>('b3')),
      );
      await gesture.moveTo(overDock);
      await tester.pump();
      expect(_dragScreenState(tester).hoveredBayId, DockBayId.b3);
      final dockOffset = avatarOffsetFrom(overDock);

      await gesture.moveTo(target);
      await tester.pump();
      expect(_dragScreenState(tester).hoveredBayId, isNull);
      final mapOffset = avatarOffsetFrom(target);

      expect(
        dockOffset.dy,
        lessThan(0),
        reason: 'the art sits above the finger',
      );
      expect(dockOffset.dx, closeTo(mapOffset.dx, .01));
      expect(dockOffset.dy, closeTo(mapOffset.dy, .01));
      await gesture.up();
      await tester.pump(const Duration(milliseconds: 300));
    });

    testWidgets('a 0.5 s hold lifts a placed rig across a refresh tick', (
      tester,
    ) async {
      final clock = TestClock(_start);
      final repository = CountingMiningSaveRepository();
      await repository.save(deployedLandingState(_start, cargo: 10));
      await pumpShell(tester, repository: repository, clock: clock);
      await _enterLanding(tester);
      await _revealGridCell(tester, landingRigCell);

      DateTime accruedAt() =>
          shellHandles(tester).controller.state.lastAccruedAtUtc;

      // Land just after a one-second tick (the loop ends within 20 ms of it),
      // then wait 0.75 s: the next tick falls ~0.25 s into the press below.
      clock.now = clock.now.add(const Duration(seconds: 2));
      final landed = accruedAt();
      while (accruedAt() == landed) {
        await tester.pump(const Duration(milliseconds: 20));
      }
      await tester.pump(const Duration(milliseconds: 750));

      clock.now = clock.now.add(const Duration(seconds: 1));
      final beforeHold = accruedAt();
      final gesture = await tester.startGesture(
        _gridCellPoint(tester, landingRigCell),
        pointer: 94,
      );

      // At 0.3 s the tick has fired and a frame has rebuilt the map, still
      // 0.2 s short of the 500 ms deadline, so the hold has not lifted yet.
      await tester.pump(const Duration(milliseconds: 300));
      expect(
        accruedAt(),
        isNot(beforeHold),
        reason: 'the one-second refresh must land during the hold',
      );
      expect(_dragMineSite(tester).dragSource, isNull);
      expect(find.byKey(const Key('mining-rig-drag-ghost')), findsNothing);

      // Past the deadline the hold that survived the refresh lifts the rig.
      await tester.pump(const Duration(milliseconds: 300));
      expect(_dragMineSite(tester).dragSource, isNotNull);
      expect(_dragMineSite(tester).view.movingFrom, landingRigCell);
      expect(find.byKey(const Key('mining-rig-drag-ghost')), findsOneWidget);
      await gesture.up();
      await tester.pump(const Duration(milliseconds: 300));
      expect(_dragMineSite(tester).dragSource, isNull);
    });

    testWidgets('a plain swipe on an occupied cell scrolls; a long press '
        'lifts and moves the rig once', (tester) async {
      final repository = CountingMiningSaveRepository();
      await repository.save(deployedLandingState(_start));
      await pumpShell(tester, repository: repository);
      await _enterLanding(tester);

      final source = landingRigCell;
      expect(_dragMineSite(tester).view.rigAt(source), isNotNull);
      final target = _dragMineSite(tester).view.movableCellsByRig[source]!
          .firstWhere((cell) {
            return (cell.y - source.y).abs() <= 2;
          });
      final top = target.y <= source.y ? target : source;
      final bottom = target.y <= source.y ? source : target;
      final sourcePoint = await _revealGridCell(tester, source);
      final scroll = _mapScrollPosition(tester);

      // A quick vertical swipe starting on the rig is a scroll, not a lift.
      final beforeSwipe = scroll.pixels;
      final swipeDelta = beforeSwipe < scroll.maxScrollExtent
          ? const Offset(0, -70)
          : const Offset(0, 70);
      await tester.dragFrom(sourcePoint, swipeDelta, pointer: 92);
      await tester.pump();
      expect(scroll.pixels, isNot(beforeSwipe));
      expect(_dragMineSite(tester).dragSource, isNull);

      // Re-reveal the pair after the swipe, then long-press to lift it.
      await _revealGridPair(tester, top, bottom);
      final lifted = _gridCellPoint(tester, source);
      final saves = repository.saveCount;
      final gesture = await tester.startGesture(lifted, pointer: 93);
      await tester.pump(const Duration(milliseconds: 600));
      expect(_dragMineSite(tester).dragSource, isNotNull);
      expect(_dragMineSite(tester).view.movingFrom, source);
      expect(find.byKey(const Key('mining-rig-drag-ghost')), findsOneWidget);
      expect(
        find.byKey(Key('mining-rig-source-${source.x}-${source.y}')),
        findsOneWidget,
        reason: 'the placed source keeps a dashed dim overlay',
      );
      expect(find.text('RELEASE TO MOVE OR RECALL'), findsOneWidget);

      final destination = _gridCellPoint(tester, target);
      await gesture.moveTo(destination);
      await tester.pump();
      expect(
        tester
            .state<MineSiteScreenState>(find.byType(MineSiteScreen))
            .dragReleaseHint,
        'RELEASE TO MOVE HERE',
      );
      await gesture.up();
      await tester.pump(const Duration(milliseconds: 300));

      expect(repository.saveCount, saves + 1);
      expect(
        shellHandles(
          tester,
        ).controller.state.sites[MiningSiteId.landingBasin]!.rigPlacements,
        [MiningRigPlacement(tier: RigTier.t1, cell: target)],
      );
      expect(find.text('Rig moved.'), findsOneWidget);
      expect(_dragMineSite(tester).dragSource, isNull);
      expect(
        tester
            .state<MineSiteScreenState>(find.byType(MineSiteScreen))
            .hoveredCell,
        isNull,
      );
    });

    testWidgets('a dock drag upgrades a matching placed rig once', (
      tester,
    ) async {
      final repository = CountingMiningSaveRepository();
      await repository.save(deployedLandingState(_start));
      await pumpShell(tester, repository: repository);
      await _enterLanding(tester);
      final source = landingRigCell;
      final point = await _revealGridCell(tester, source);
      final saves = repository.saveCount;

      final gesture = await tester.startGesture(
        tester.getCenter(find.byKey(const ValueKey<String>('b2'))),
        pointer: 99,
      );
      await tester.pump();
      await gesture.moveBy(const Offset(0, -24));
      await tester.pump();
      await gesture.moveTo(point);
      await tester.pump();
      await gesture.up();
      await tester.pump(const Duration(milliseconds: 300));

      final state = shellHandles(tester).controller.state;
      expect(repository.saveCount, saves + 1);
      expect(state.docks[MiningPlanetId.homeworld]![DockBayId.b2], isNull);
      expect(state.sites[MiningSiteId.landingBasin]!.rigPlacements, [
        MiningRigPlacement(tier: RigTier.t2, cell: source),
      ]);
      expect(find.text('Rig upgraded.'), findsOneWidget);
    });

    testWidgets('a release on an enabled Sell rejects without selling', (
      tester,
    ) async {
      final repository = CountingMiningSaveRepository();
      await repository.save(deployedLandingState(_start, cargo: 50));
      final effects = FakeBackgroundMusicPlayer();
      final audio = AudioManager(
        backgroundMusicPlayer: FakeBackgroundMusicPlayer(),
        soundEffectPlayer: effects,
      );
      addTearDown(audio.dispose);
      await pumpShell(tester, repository: repository, audioManager: audio);
      await _enterLanding(tester);
      expect(_dragMineSite(tester).view.canSell, isTrue);
      final saves = repository.saveCount;

      final gesture = await tester.startGesture(
        tester.getCenter(find.byKey(const ValueKey<String>('b2'))),
        pointer: 98,
      );
      await tester.pump();
      await gesture.moveBy(const Offset(0, -24));
      await tester.pump();
      await gesture.moveTo(
        tester.getCenter(find.byKey(const Key('mine-site-sell'))),
      );
      await tester.pump();
      await gesture.up();
      await tester.pump(const Duration(milliseconds: 300));

      expect(repository.saveCount, saves);
      expect(
        shellHandles(
          tester,
        ).controller.state.sites[MiningSiteId.landingBasin]!.storedAmount,
        50,
      );
      expect(
        effects.playedAssets.where((path) => path == 'audio/reject.wav'),
        hasLength(1),
      );
      expect(_dragMineSite(tester).dragSource, isNull);
    });

    testWidgets('a real drop on a locked cell reports the exact band copy', (
      tester,
    ) async {
      final repository = CountingMiningSaveRepository();
      await repository.save(MiningSave.initial(nowUtc: _start));
      await pumpShell(tester, repository: repository);
      await _enterLanding(tester);
      final site = MiningContentRegistry.stellarMining().site(
        MiningSiteId.landingBasin,
      );
      final seam = site.deposits.firstWhere((deposit) => deposit.size == 2);
      final lockedCell = site.perimeterCellsByDeposit[seam]!.first;
      final message = _dragMineSite(
        tester,
      ).view.bandLockMessage(bandForDeposit(seam));
      final point = await _revealGridCell(tester, lockedCell);
      final saves = repository.saveCount;

      final gesture = await tester.startGesture(
        tester.getCenter(find.byKey(const ValueKey<String>('b1'))),
        pointer: 97,
      );
      await tester.pump();
      await gesture.moveBy(const Offset(0, -24));
      await tester.pump();
      await gesture.moveTo(point);
      await tester.pump();
      await gesture.up();
      await tester.pump(const Duration(milliseconds: 300));

      expect(
        find.descendant(
          of: find.byKey(const Key('mining-result-panel')),
          matching: find.text(message),
        ),
        findsOneWidget,
      );
      expect(repository.saveCount, saves);
      expect(
        shellHandles(
          tester,
        ).controller.state.sites[MiningSiteId.landingBasin]!.rigPlacements,
        isEmpty,
      );
    });

    testWidgets('a long press moves a rig at the 412x915 portrait size', (
      tester,
    ) async {
      final repository = CountingMiningSaveRepository();
      await repository.save(deployedLandingState(_start));
      await pumpShell(
        tester,
        repository: repository,
        viewport: const Size(412, 915),
      );
      await _enterLanding(tester);
      final source = landingRigCell;
      final target = _dragMineSite(tester).view.movableCellsByRig[source]!
          .firstWhere((cell) {
            return (cell.y - source.y).abs() <= 2;
          });
      final top = target.y <= source.y ? target : source;
      final bottom = target.y <= source.y ? source : target;
      await _revealGridPair(tester, top, bottom);
      final saves = repository.saveCount;

      final gesture = await tester.startGesture(
        _gridCellPoint(tester, source),
        pointer: 96,
      );
      await tester.pump(const Duration(milliseconds: 600));
      expect(_dragMineSite(tester).dragSource, isNotNull);
      await gesture.moveTo(_gridCellPoint(tester, target));
      await tester.pump();
      await gesture.up();
      await tester.pump(const Duration(milliseconds: 300));

      expect(repository.saveCount, saves + 1);
      expect(
        shellHandles(
          tester,
        ).controller.state.sites[MiningSiteId.landingBasin]!.rigPlacements,
        [MiningRigPlacement(tier: RigTier.t1, cell: target)],
      );
    });

    testWidgets('a placed long press recalls to the first empty bay', (
      tester,
    ) async {
      final repository = CountingMiningSaveRepository();
      await repository.save(deployedLandingState(_start));
      await pumpShell(tester, repository: repository);
      await _enterLanding(tester);
      final source = landingRigCell;
      final point = await _revealGridCell(tester, source);
      final saves = repository.saveCount;

      final gesture = await tester.startGesture(point, pointer: 94);
      await tester.pump(const Duration(milliseconds: 600));
      expect(_dragMineSite(tester).dragSource, isNotNull);
      await gesture.moveTo(
        tester.getCenter(find.byKey(const ValueKey<String>('b2'))),
      );
      await tester.pump();
      expect(
        tester
            .state<MineSiteScreenState>(find.byType(MineSiteScreen))
            .dragReleaseHint,
        'RELEASE TO RECALL',
      );
      await gesture.up();
      await tester.pump(const Duration(milliseconds: 300));

      final state = shellHandles(tester).controller.state;
      expect(repository.saveCount, saves + 1);
      expect(state.sites[MiningSiteId.landingBasin]!.rigPlacements, isEmpty);
      expect(state.docks[MiningPlanetId.homeworld]![DockBayId.b1], RigTier.t1);
      expect(state.docks[MiningPlanetId.homeworld]![DockBayId.b2], RigTier.t1);
      expect(find.text('Rig recalled.'), findsOneWidget);
    });

    testWidgets('a placed drag rings only legal same-tier merge targets and '
        'shows the merge copy', (tester) async {
      final repository = CountingMiningSaveRepository();
      final source = landingRigCell;
      const target = MiningGridCell(2, 19);
      await repository.save(
        _landingRigsState([
          MiningRigPlacement(tier: RigTier.t2, cell: source),
          const MiningRigPlacement(tier: RigTier.t2, cell: target),
          const MiningRigPlacement(
            tier: RigTier.t1,
            cell: MiningGridCell(4, 19),
          ),
          const MiningRigPlacement(
            tier: RigTier.t5,
            cell: MiningGridCell(7, 19),
          ),
        ]),
      );
      await pumpShell(tester, repository: repository);
      await _enterLanding(tester);
      await _revealGridCell(tester, source);

      final gesture = await tester.startGesture(
        _gridCellPoint(tester, source),
        pointer: 118,
      );
      await tester.pump(const Duration(milliseconds: 600));
      expect(_dragMineSite(tester).dragSource, isNotNull);
      expect(_dragMineSite(tester).view.movingFrom, source);
      await gesture.moveTo(_gridCellPoint(tester, target));
      await tester.pump();

      final view = _dragMineSite(tester).view;
      final painter = _gridPainter(tester);
      expect(painter.upgradeableCells, {target});
      expect(painter.upgradeableCells, isNot(contains(source)));
      expect(painter.moveCells, view.movableCellsByRig[source]);
      expect(painter.moveCells, isNot(contains(target)));
      expect(_dragScreenState(tester).hoveredCell, target);
      expect(
        _dragScreenState(tester).dragReleaseHint,
        'RELEASE TO MERGE · T2 + T2 → T3',
      );

      await gesture.cancel();
      await tester.pump();
      expect(_dragMineSite(tester).dragSource, isNull);
    });

    testWidgets('a placed merge saves once and rewards the target cell', (
      tester,
    ) async {
      final repository = CountingMiningSaveRepository();
      final source = landingRigCell;
      const target = MiningGridCell(2, 19);
      await repository.save(
        _landingRigsState([
          MiningRigPlacement(tier: RigTier.t2, cell: source),
          const MiningRigPlacement(tier: RigTier.t2, cell: target),
        ]),
      );
      final audio = RecordingAudioManager();
      addTearDown(audio.dispose);
      await pumpShell(tester, repository: repository, audioManager: audio);
      await _enterLanding(tester);
      await _revealGridCell(tester, source);
      final saves = repository.saveCount;

      final gesture = await tester.startGesture(
        _gridCellPoint(tester, source),
        pointer: 119,
      );
      await tester.pump(const Duration(milliseconds: 600));
      await gesture.moveTo(_gridCellPoint(tester, target));
      await tester.pump();
      expect(
        _dragScreenState(tester).dragReleaseHint,
        'RELEASE TO MERGE · T2 + T2 → T3',
      );
      await gesture.up();
      await tester.binding.idle();
      await tester.pump(const Duration(milliseconds: 100));

      final state = shellHandles(tester).controller.state;
      expect(repository.saveCount, saves + 1);
      expect(state.sites[MiningSiteId.landingBasin]!.rigPlacements, [
        const MiningRigPlacement(tier: RigTier.t3, cell: target),
      ]);
      expect(find.text('Rigs merged.'), findsOneWidget);
      expect(audio.count(GameSound.merge), 1);
      expect(audio.count(GameSound.reject), 0);
      final shown = _dragMineSite(tester).mergeReward!;
      expect(shown.bayId, isNull);
      expect(shown.cell, target);
      expect(shown.tier, RigTier.t3);
      expect(find.byKey(const Key('mining-merge-reward')), findsOneWidget);
      expect(find.text('T3!'), findsOneWidget);
    });

    testWidgets('a placed merge under reduced motion shows only the static '
        'tier label', (tester) async {
      final repository = CountingMiningSaveRepository();
      final source = landingRigCell;
      const target = MiningGridCell(2, 19);
      await repository.save(
        _landingRigsState([
          MiningRigPlacement(tier: RigTier.t2, cell: source),
          const MiningRigPlacement(tier: RigTier.t2, cell: target),
        ]),
      );
      await pumpShell(tester, repository: repository, disableAnimations: true);
      await _enterLanding(tester);
      await _revealGridCell(tester, source);

      final gesture = await tester.startGesture(
        _gridCellPoint(tester, source),
        pointer: 121,
      );
      await tester.pump(const Duration(milliseconds: 600));
      await gesture.moveTo(_gridCellPoint(tester, target));
      await tester.pump();
      await gesture.up();
      await tester.binding.idle();
      await tester.pump(const Duration(milliseconds: 100));

      expect(_dragMineSite(tester).mergeReward!.tier, RigTier.t3);
      final reward = find.byKey(const Key('mining-merge-reward'));
      expect(reward, findsOneWidget);
      expect(find.text('T3!'), findsOneWidget);
      expect(
        find.descendant(
          of: reward,
          matching: find.byType(TweenAnimationBuilder<double>),
        ),
        findsNothing,
      );
      expect(
        find.descendant(of: reward, matching: find.byType(Image)),
        findsNothing,
        reason: 'no burst under reduced motion',
      );
    });

    testWidgets('a placed merge onto a different tier rejects without a '
        'controller call', (tester) async {
      final repository = CountingMiningSaveRepository();
      final sourceCell = landingRigCell;
      const targetCell = MiningGridCell(2, 19);
      await repository.save(
        _landingRigsState([
          MiningRigPlacement(tier: RigTier.t2, cell: sourceCell),
          const MiningRigPlacement(tier: RigTier.t1, cell: targetCell),
        ]),
      );
      final audio = RecordingAudioManager();
      addTearDown(audio.dispose);
      await pumpShell(tester, repository: repository, audioManager: audio);
      await _enterLanding(tester);
      await _selectBay(tester, DockBayId.b2);
      expect(_dragMineSite(tester).fleetDock.selectedBayId, DockBayId.b2);
      await _revealGridCell(tester, sourceCell);
      final saves = repository.saveCount;

      final source = _dragPlacedSource(tester, sourceCell);
      await _dragBegin(tester, source);
      _dragMineSite(tester).onGridDrop!(source, targetCell);
      expect(
        shellHandles(tester).controller.isBusy,
        isFalse,
        reason: 'a rejected drop must not enqueue a controller mutation',
      );
      await tester.pump(const Duration(milliseconds: 300));

      expect(audio.count(GameSound.reject), 1);
      expect(find.text('Rigs must be the same tier.'), findsOneWidget);
      expect(repository.saveCount, saves);
      expect(_dragMineSite(tester).fleetDock.selectedBayId, DockBayId.b2);
      expect(
        shellHandles(
          tester,
        ).controller.state.sites[MiningSiteId.landingBasin]!.rigPlacements,
        [
          MiningRigPlacement(tier: RigTier.t2, cell: sourceCell),
          const MiningRigPlacement(tier: RigTier.t1, cell: targetCell),
        ],
      );
      expect(_dragMineSite(tester).dragSource, isNull);
    });

    testWidgets('a cargo-blocked placed merge shows no ring and rejects '
        'without saving', (tester) async {
      final repository = CountingMiningSaveRepository();
      final sourceCell = landingRigCell;
      const targetCell = MiningGridCell(2, 19);
      await repository.save(
        _landingRigsState([
          MiningRigPlacement(tier: RigTier.t2, cell: sourceCell),
          const MiningRigPlacement(tier: RigTier.t2, cell: targetCell),
        ], cargo: 1800.5),
      );
      final audio = RecordingAudioManager();
      addTearDown(audio.dispose);
      await pumpShell(tester, repository: repository, audioManager: audio);
      await _enterLanding(tester);
      await _revealGridCell(tester, sourceCell);
      final saves = repository.saveCount;

      final gesture = await tester.startGesture(
        _gridCellPoint(tester, sourceCell),
        pointer: 120,
      );
      await tester.pump(const Duration(milliseconds: 600));
      await gesture.moveTo(_gridCellPoint(tester, targetCell));
      await tester.pump();

      final view = _dragMineSite(tester).view;
      expect(
        view.upgradeableCells,
        isEmpty,
        reason: 'a cargo-blocked target shows no gold ring',
      );
      expect(_gridPainter(tester).upgradeableCells, isEmpty);
      expect(_dragScreenState(tester).hoveredCell, targetCell);
      expect(
        _dragScreenState(tester).dragHoverHint,
        'Sell cargo before merging these rigs.',
      );
      expect(
        _dragScreenState(tester).dragReleaseHint,
        'Sell cargo before merging these rigs.',
      );

      final source = _dragMineSite(tester).dragSource!;
      _dragMineSite(tester).onGridDrop!(source, targetCell);
      expect(
        shellHandles(tester).controller.isBusy,
        isFalse,
        reason: 'a blocked release must not enqueue a controller mutation',
      );
      await tester.pump(const Duration(milliseconds: 300));

      expect(audio.count(GameSound.reject), 1);
      expect(
        find.text('Sell cargo before merging these rigs.'),
        findsOneWidget,
      );
      expect(repository.saveCount, saves);
      expect(
        shellHandles(
          tester,
        ).controller.state.sites[MiningSiteId.landingBasin]!.rigPlacements,
        [
          MiningRigPlacement(tier: RigTier.t2, cell: sourceCell),
          const MiningRigPlacement(tier: RigTier.t2, cell: targetCell),
        ],
      );
      expect(_dragMineSite(tester).dragSource, isNull);
      await gesture.cancel();
      await tester.pump();
    });

    testWidgets('a fitting vertical dock starts a straight bay-to-bay merge '
        'and a horizontal drag deploys', (tester) async {
      final repository = CountingMiningSaveRepository();
      await repository.save(MiningSave.initial(nowUtc: _start));
      await pumpShell(
        tester,
        repository: repository,
        viewport: const Size(915, 412),
      );
      await _enterLanding(tester);

      final draggable = tester.widget<Draggable<MiningRigDragData>>(
        find.byKey(const ValueKey<String>('fleet-bay-drag-b1')),
      );
      expect(
        draggable.affinity,
        isNull,
        reason: 'a fitting vertical dock keeps unrestricted drag initiation',
      );

      final saves = repository.saveCount;
      final merge = await tester.startGesture(
        tester.getCenter(find.byKey(const ValueKey<String>('b1'))),
        pointer: 95,
      );
      await tester.pump();
      await merge.moveBy(const Offset(0, 24));
      await tester.pump();
      await merge.moveTo(
        tester.getCenter(find.byKey(const ValueKey<String>('b2'))),
      );
      await tester.pump();
      await merge.up();
      await tester.pump(const Duration(milliseconds: 300));

      var state = shellHandles(tester).controller.state;
      expect(repository.saveCount, saves + 1);
      expect(state.docks[MiningPlanetId.homeworld]![DockBayId.b1], isNull);
      expect(state.docks[MiningPlanetId.homeworld]![DockBayId.b2], RigTier.t2);
      expect(find.text('Rigs merged.'), findsOneWidget);

      // The same landscape dock is a horizontal source for the map target.
      final deployCell = _freeLandingDeployCell;
      final target = await _revealGridCell(tester, deployCell);
      final deploy = await tester.startGesture(
        tester.getCenter(find.byKey(const ValueKey<String>('b2'))),
        pointer: 96,
      );
      await tester.pump();
      await deploy.moveBy(const Offset(-30, 0));
      await tester.pump();
      await deploy.moveTo(target);
      await tester.pump();
      await deploy.up();
      await tester.pump(const Duration(milliseconds: 300));

      state = shellHandles(tester).controller.state;
      expect(repository.saveCount, saves + 2);
      expect(state.docks[MiningPlanetId.homeworld]![DockBayId.b2], isNull);
      expect(state.sites[MiningSiteId.landingBasin]!.rigPlacements, [
        MiningRigPlacement(tier: RigTier.t2, cell: deployCell),
      ]);
    });

    testWidgets('an overflowing vertical dock scrolls from a bay and still '
        'starts a sideways merge', (tester) async {
      final repository = CountingMiningSaveRepository();
      await repository.save(MiningSave.initial(nowUtc: _start));
      await pumpShell(
        tester,
        repository: repository,
        viewport: const Size(640, 360),
      );
      await _enterLanding(tester);
      // The measured overflow lands in a post-frame setState, then rebuilds.
      await tester.pump();

      expect(
        tester
            .widget<Draggable<MiningRigDragData>>(
              find.byKey(const ValueKey<String>('fleet-bay-drag-b1')),
            )
            .affinity,
        Axis.horizontal,
        reason: 'only an actually overflowing dock restricts initiation',
      );

      final dockScroll = tester
          .state<ScrollableState>(
            find
                .descendant(
                  of: find.byKey(const Key('fleet-dock')),
                  matching: find.byType(Scrollable),
                )
                .first,
          )
          .position;
      expect(dockScroll.maxScrollExtent, greaterThan(0));
      // A straight vertical swipe on an occupied bay scrolls the dock.
      await tester.dragFrom(
        tester.getCenter(find.byKey(const ValueKey<String>('b2'))),
        const Offset(0, 60),
      );
      await tester.pump();
      expect(dockScroll.pixels, greaterThan(0));
      expect(_dragMineSite(tester).dragSource, isNull);

      final saves = repository.saveCount;
      final merge = await tester.startGesture(
        tester.getCenter(find.byKey(const ValueKey<String>('b1'))),
        pointer: 98,
      );
      await tester.pump();
      await merge.moveBy(const Offset(-40, 0));
      await tester.pump();
      await merge.moveTo(
        tester.getCenter(find.byKey(const ValueKey<String>('b2'))),
      );
      await tester.pump();
      expect(
        find.text('RELEASE TO MERGE · T1 + T1 → T2'),
        findsOneWidget,
        reason: 'the landscape ghost carries the full release copy',
      );
      expect(
        find.text('MERGE'),
        findsOneWidget,
        reason: 'the 56dp FLEET label keeps only the compact token',
      );

      // A second finger scrolling the dock clears the screen hover; moving the
      // owner back over the same bay must report it again.
      final hovered = tester.state<MineSiteScreenState>(
        find.byType(MineSiteScreen),
      );
      expect(hovered.hoveredBayId, DockBayId.b2);
      final scroll = await tester.startGesture(
        tester.getCenter(find.text('MERGE')),
        pointer: 97,
      );
      await scroll.moveBy(const Offset(0, -40));
      await tester.pump();
      await scroll.up();
      await tester.pump();
      expect(hovered.hoveredBayId, isNull);
      await merge.moveTo(
        tester.getCenter(find.byKey(const ValueKey<String>('b2'))),
      );
      await tester.pump();
      expect(hovered.hoveredBayId, DockBayId.b2);
      expect(find.text('RELEASE TO MERGE · T1 + T1 → T2'), findsOneWidget);

      await merge.up();
      await tester.pump(const Duration(milliseconds: 300));

      final state = shellHandles(tester).controller.state;
      expect(repository.saveCount, saves + 1);
      expect(state.docks[MiningPlanetId.homeworld]![DockBayId.b1], isNull);
      expect(state.docks[MiningPlanetId.homeworld]![DockBayId.b2], RigTier.t2);
    });

    testWidgets('HUD, rail, navigation, Spawn, Build and Sell reject a drop '
        'once without mutating', (tester) async {
      final repository = CountingMiningSaveRepository();
      await repository.save(MiningSave.initial(nowUtc: _start));
      final effects = FakeBackgroundMusicPlayer();
      final audio = AudioManager(
        backgroundMusicPlayer: FakeBackgroundMusicPlayer(),
        soundEffectPlayer: effects,
      );
      addTearDown(audio.dispose);
      await pumpShell(tester, repository: repository, audioManager: audio);
      await _enterLanding(tester);

      final targets = <String, Offset>{
        'cash': tester.getCenter(find.byKey(const Key('mining-cash-chip'))),
        'disabled sell': tester.getCenter(
          find.byKey(const Key('mine-site-sell')),
        ),
        'rail': tester.getCenter(
          find.byKey(const Key('mining-depth-rail-seams')),
        ),
        'navigation': tester.getCenter(
          find.byKey(const Key('mining-nav-siteDeck')),
        ),
        'spawn': tester.getCenter(find.byKey(const Key('fleet-dock-spawn'))),
        'build': tester.getCenter(find.byKey(const Key('fleet-dock-build'))),
      };
      final saves = repository.saveCount;
      var rejects = 0;
      for (final entry in targets.entries) {
        final gesture = await tester.startGesture(
          tester.getCenter(find.byKey(const ValueKey<String>('b1'))),
          pointer: 99,
        );
        await tester.pump();
        await gesture.moveBy(const Offset(0, -20));
        await tester.pump();
        await gesture.moveTo(entry.value);
        await tester.pump();
        await gesture.up();
        await tester.pump(const Duration(milliseconds: 300));
        rejects++;
        expect(
          effects.playedAssets.where((path) => path == 'audio/reject.wav'),
          hasLength(rejects),
          reason: entry.key,
        );
        expect(repository.saveCount, saves, reason: entry.key);
        expect(_dragMineSite(tester).dragSource, isNull, reason: entry.key);
        expect(
          shellHandles(
            tester,
          ).controller.state.docks[MiningPlanetId.homeworld]![DockBayId.b1],
          RigTier.t1,
          reason: entry.key,
        );
      }
      expect(
        shellHandles(
          tester,
        ).controller.state.sites[MiningSiteId.landingBasin]!.rigPlacements,
        isEmpty,
      );
      expect(find.text('Drop on a highlighted target.'), findsOneWidget);
    });

    testWidgets('a second finger on the same bay cannot own the drag', (
      tester,
    ) async {
      final repository = CountingMiningSaveRepository();
      await repository.save(MiningSave.initial(nowUtc: _start));
      await pumpShell(tester, repository: repository);
      await _enterLanding(tester);
      final target = await _revealGridCell(tester, _freeLandingDeployCell);
      final saves = repository.saveCount;
      final bay = tester.getCenter(find.byKey(const ValueKey<String>('b1')));

      // Both fingers land on the same source before the drag starts; the field
      // used to record only the last pointer down.
      final first = await tester.startGesture(bay, pointer: 71);
      await tester.pump();
      final second = await tester.startGesture(bay, pointer: 72);
      await tester.pump();
      await first.moveBy(const Offset(0, -24));
      await tester.pump();
      final owner = _dragMineSite(tester).dragSource;
      expect(owner, isNotNull);
      expect(owner!.pointer, 71, reason: 'the first finger owns the gesture');
      await first.moveTo(target);
      await tester.pump();

      // The second finger cannot steal, mutate or clear the owned session.
      await second.moveTo(tester.getCenter(find.byKey(const ValueKey('b3'))));
      await tester.pump();
      await second.up();
      await tester.pump();
      expect(_dragMineSite(tester).dragSource, same(owner));
      expect(owner.pointer, 71);
      expect(repository.saveCount, saves);
      expect(
        shellHandles(
          tester,
        ).controller.state.docks[MiningPlanetId.homeworld]![DockBayId.b3],
        isNull,
      );

      await first.up();
      await tester.pump(const Duration(milliseconds: 300));
      expect(repository.saveCount, saves + 1);
      expect(
        shellHandles(
          tester,
        ).controller.state.sites[MiningSiteId.landingBasin]!.rigPlacements,
        [MiningRigPlacement(tier: RigTier.t1, cell: _freeLandingDeployCell)],
      );
    });

    testWidgets('the finger that actually starts the drag owns the session', (
      tester,
    ) async {
      final repository = CountingMiningSaveRepository();
      await repository.save(MiningSave.initial(nowUtc: _start));
      await pumpShell(tester, repository: repository);
      await _enterLanding(tester);
      final target = await _revealGridCell(tester, _freeLandingDeployCell);
      final saves = repository.saveCount;
      final bay = tester.getCenter(find.byKey(const ValueKey<String>('b1')));

      final idle = await tester.startGesture(bay, pointer: 73);
      await tester.pump();
      final mover = await tester.startGesture(bay, pointer: 74);
      await tester.pump();
      // The second finger is the one that moves past the slop and owns the
      // framework avatar, so the shell session must carry its pointer.
      await mover.moveBy(const Offset(0, -24));
      await tester.pump();
      final owner = _dragMineSite(tester).dragSource;
      expect(owner, isNotNull);
      expect(owner!.pointer, 74);
      await mover.moveTo(target);
      await tester.pump();

      // The idle first finger lifting first must not reject or clear it.
      await idle.up();
      await tester.pump();
      expect(_dragMineSite(tester).dragSource, same(owner));
      expect(repository.saveCount, saves);

      await mover.up();
      await tester.pump(const Duration(milliseconds: 300));
      expect(repository.saveCount, saves + 1);
      expect(
        shellHandles(
          tester,
        ).controller.state.sites[MiningSiteId.landingBasin]!.rigPlacements,
        [MiningRigPlacement(tier: RigTier.t1, cell: _freeLandingDeployCell)],
      );
    });

    testWidgets('two fingers on one placed rig leave the first long press '
        'in charge', (tester) async {
      final repository = CountingMiningSaveRepository();
      await repository.save(deployedLandingState(_start));
      await pumpShell(tester, repository: repository);
      await _enterLanding(tester);
      final moves = _dragMineSite(
        tester,
      ).view.movableCellsByRig[landingRigCell]!.toList(growable: false);
      final target = moves.firstWhere(
        (cell) => (cell.y - landingRigCell.y).abs() <= 2,
      );
      final top = target.y <= landingRigCell.y ? target : landingRigCell;
      final bottom = target.y <= landingRigCell.y ? landingRigCell : target;
      await _revealGridPair(tester, top, bottom);
      final point = _gridCellPoint(tester, landingRigCell);
      final saves = repository.saveCount;

      final first = await tester.startGesture(point, pointer: 81);
      await tester.pump(const Duration(milliseconds: 200));
      final second = await tester.startGesture(point, pointer: 82);
      // The first finger's long-press timer fires before the second's.
      await tester.pump(const Duration(milliseconds: 400));
      final owner = _dragMineSite(tester).dragSource;
      expect(owner, isNotNull);
      expect(owner!.pointer, 81, reason: 'the first long press owns the lift');

      await second.moveBy(const Offset(0, 8));
      await tester.pump();
      await second.up();
      await tester.pump();
      expect(_dragMineSite(tester).dragSource, same(owner));
      expect(repository.saveCount, saves);

      await first.moveTo(_gridCellPoint(tester, target));
      await tester.pump();
      await first.up();
      await tester.pump(const Duration(milliseconds: 300));
      expect(repository.saveCount, saves + 1);
      expect(
        shellHandles(
          tester,
        ).controller.state.sites[MiningSiteId.landingBasin]!.rigPlacements,
        [MiningRigPlacement(tier: RigTier.t1, cell: target)],
      );
    });

    testWidgets('a dock drag drops on the map before the shell repaints', (
      tester,
    ) async {
      final repository = CountingMiningSaveRepository();
      await repository.save(MiningSave.initial(nowUtc: _start));
      await pumpShell(tester, repository: repository);
      await _enterLanding(tester);
      final target = await _revealGridCell(tester, _freeLandingDeployCell);
      final saves = repository.saveCount;

      final gesture = await tester.startGesture(
        tester.getCenter(find.byKey(const ValueKey<String>('b1'))),
        pointer: 101,
      );
      // No pump from here to release: the target must resolve the gesture from
      // the shell's synchronous owner, not from rebuilt props.
      await gesture.moveBy(const Offset(0, -24));
      await gesture.moveTo(target);
      await gesture.up();
      await tester.pump(const Duration(milliseconds: 300));

      expect(repository.saveCount, saves + 1);
      expect(
        shellHandles(
          tester,
        ).controller.state.sites[MiningSiteId.landingBasin]!.rigPlacements,
        [MiningRigPlacement(tier: RigTier.t1, cell: _freeLandingDeployCell)],
      );
      expect(find.text('Rig deployed.'), findsOneWidget);
      expect(_dragMineSite(tester).dragSource, isNull);
    });

    testWidgets('a target hover resolved before the repaint survives it', (
      tester,
    ) async {
      final repository = CountingMiningSaveRepository();
      await repository.save(MiningSave.initial(nowUtc: _start));
      await pumpShell(tester, repository: repository);
      await _enterLanding(tester);
      final target = await _revealGridCell(tester, _freeLandingDeployCell);

      final gesture = await tester.startGesture(
        tester.getCenter(find.byKey(const ValueKey<String>('b1'))),
        pointer: 103,
      );
      // Enter the map target before any repaint publishes the shell's owner.
      await gesture.moveBy(const Offset(0, -24));
      await gesture.moveTo(target);
      var screen = tester.state<MineSiteScreenState>(
        find.byType(MineSiteScreen),
      );
      expect(
        tester.widget<MineSiteScreen>(find.byType(MineSiteScreen)).dragSource,
        isNull,
        reason: 'the target resolved the owner before the props caught up',
      );
      expect(screen.hoveredCell, _freeLandingDeployCell);

      // The owner repaint must keep the valid hover and derive its copy.
      await tester.pump();
      screen = tester.state<MineSiteScreenState>(find.byType(MineSiteScreen));
      expect(
        tester.widget<MineSiteScreen>(find.byType(MineSiteScreen)).dragSource,
        isNotNull,
      );
      expect(screen.hoveredCell, _freeLandingDeployCell);
      expect(screen.dragReleaseHint, startsWith('RELEASE TO PLACE'));
      expect(
        tester.widget<MiningGridMap>(find.byType(MiningGridMap)).hoveredCell,
        _freeLandingDeployCell,
        reason: 'the highlight also survives the repaint',
      );

      // Holding still keeps it; no further move is needed.
      await tester.pump(const Duration(milliseconds: 100));
      screen = tester.state<MineSiteScreenState>(find.byType(MineSiteScreen));
      expect(screen.hoveredCell, _freeLandingDeployCell);

      await gesture.up();
      await tester.pump(const Duration(milliseconds: 300));
      expect(_dragMineSite(tester).dragSource, isNull);
      expect(screen.hoveredCell, isNull);
    });

    testWidgets('a grid scroll before the owner repaint clears a pre-repaint '
        'hover', (tester) async {
      final repository = CountingMiningSaveRepository();
      await repository.save(MiningSave.initial(nowUtc: _start));
      await pumpShell(tester, repository: repository);
      await _enterLanding(tester);
      final target = await _revealGridCell(tester, _freeLandingDeployCell);

      final gesture = await tester.startGesture(
        tester.getCenter(find.byKey(const ValueKey<String>('b1'))),
        pointer: 131,
      );
      // Enter the map target before any repaint publishes the shell's owner.
      await gesture.moveBy(const Offset(0, -24));
      await gesture.moveTo(target);
      final screen = tester.state<MineSiteScreenState>(
        find.byType(MineSiteScreen),
      );
      expect(screen.hoveredCell, _freeLandingDeployCell);
      expect(
        tester.widget<MineSiteScreen>(find.byType(MineSiteScreen)).dragSource,
        isNull,
        reason: 'the hover landed before the owner repaint',
      );

      // A second finger scrolls the grid before that repaint. The cached cell
      // is no longer under the pointer even though the props still show no
      // drag, so the scroll must invalidate it without consulting them.
      final scroll = await tester.startGesture(
        tester.getCenter(find.byKey(const Key('mining-grid-scroll'))),
        pointer: 132,
      );
      final pixels = _mapScrollPosition(tester).pixels;
      await scroll.moveBy(const Offset(0, 20));
      await scroll.moveBy(const Offset(0, 60));
      expect(_mapScrollPosition(tester).pixels, isNot(pixels));
      expect(screen.hoveredCell, isNull);

      await scroll.up();
      await gesture.up();
      await tester.pump(const Duration(milliseconds: 300));
      expect(_dragMineSite(tester).dragSource, isNull);
      expect(screen.hoveredCell, isNull);
    });

    testWidgets('a grid scroll before the owner repaint keeps a pre-repaint '
        'dock bay hover', (tester) async {
      final repository = CountingMiningSaveRepository();
      await repository.save(deployedLandingState(_start));
      await pumpShell(tester, repository: repository);
      await _enterLanding(tester);
      final point = await _revealGridCell(tester, landingRigCell);
      final saves = repository.saveCount;

      final gesture = await tester.startGesture(point, pointer: 133);
      // Fire the long-press timer without a frame, then hover the dock bay:
      // the shell claim and the bay hover both resolve synchronously.
      await tester.binding.delayed(const Duration(milliseconds: 600));
      final bay = tester.getCenter(find.byKey(const ValueKey<String>('b2')));
      await gesture.moveTo(bay);
      final screen = tester.state<MineSiteScreenState>(
        find.byType(MineSiteScreen),
      );
      expect(screen.hoveredBayId, DockBayId.b2);
      expect(screen.hoveredCell, isNull);
      expect(screen.dragReleaseHint, 'RELEASE TO RECALL');
      expect(
        tester.widget<MineSiteScreen>(find.byType(MineSiteScreen)).dragSource,
        isNull,
        reason: 'the bay hover landed before the owner repaint',
      );

      // A second finger scrolls the grid before that repaint. The dock target
      // did not move, so this may invalidate only the cached grid cell.
      final scroll = await tester.startGesture(
        tester.getCenter(find.byKey(const Key('mining-grid-scroll'))),
        pointer: 134,
      );
      final pixels = _mapScrollPosition(tester).pixels;
      await scroll.moveBy(const Offset(0, 20));
      await scroll.moveBy(const Offset(0, 60));
      expect(_mapScrollPosition(tester).pixels, isNot(pixels));
      expect(screen.hoveredBayId, DockBayId.b2);
      expect(screen.hoveredCell, isNull);
      expect(screen.dragReleaseHint, 'RELEASE TO RECALL');

      // The preserved hover still describes the real drop: recall once.
      await scroll.up();
      await gesture.moveTo(bay);
      await gesture.up();
      await tester.pump(const Duration(milliseconds: 300));
      expect(repository.saveCount, saves + 1);
      final state = shellHandles(tester).controller.state;
      expect(state.sites[MiningSiteId.landingBasin]!.rigPlacements, isEmpty);
      expect(state.docks[MiningPlanetId.homeworld]![DockBayId.b1], RigTier.t1);
      expect(screen.hoveredBayId, isNull);
      expect(_dragMineSite(tester).dragSource, isNull);
    });

    testWidgets('a placed drag recalls before the shell repaints', (
      tester,
    ) async {
      final repository = CountingMiningSaveRepository();
      await repository.save(deployedLandingState(_start));
      await pumpShell(tester, repository: repository);
      await _enterLanding(tester);
      final point = await _revealGridCell(tester, landingRigCell);
      final saves = repository.saveCount;

      final gesture = await tester.startGesture(point, pointer: 106);
      // Fire the long-press timer without a frame: the shell projects its
      // owner synchronously inside the timer, so this release proves the bay
      // target resolved that owner without any repaint of the widget props.
      await tester.binding.delayed(const Duration(milliseconds: 600));
      // No pump from here to release: the bay target must resolve the placed
      // gesture from the shell's synchronous owner.
      await gesture.moveTo(
        tester.getCenter(find.byKey(const ValueKey<String>('b2'))),
      );
      await gesture.up();
      await tester.pump(const Duration(milliseconds: 300));

      expect(repository.saveCount, saves + 1);
      final state = shellHandles(tester).controller.state;
      expect(state.sites[MiningSiteId.landingBasin]!.rigPlacements, isEmpty);
      expect(state.docks[MiningPlanetId.homeworld]![DockBayId.b1], RigTier.t1);
      expect(find.text('Rig recalled.'), findsOneWidget);
      expect(_dragMineSite(tester).dragSource, isNull);
    });

    testWidgets('a placed landscape drag shows the full copy and clamps it to '
        'the viewport', (tester) async {
      final repository = CountingMiningSaveRepository();
      await repository.save(deployedLandingState(_start));
      await pumpShell(
        tester,
        repository: repository,
        viewport: const Size(874, 402),
      );
      await _enterLanding(tester);
      final point = await _revealGridCell(tester, landingRigCell);

      final gesture = await tester.startGesture(point, pointer: 108);
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pump();
      expect(
        find.text('RELEASE TO MOVE OR RECALL'),
        findsOneWidget,
        reason: 'a placed drag also carries the full release copy',
      );

      // Near the top-right corner the label must clamp inside the viewport.
      await gesture.moveTo(const Offset(868, 6));
      await tester.pump();
      final label = tester.getRect(find.text('RELEASE TO MOVE OR RECALL'));
      expect(label.left, greaterThanOrEqualTo(8));
      expect(label.top, greaterThanOrEqualTo(8));
      expect(label.right, lessThanOrEqualTo(874 - 8));
      expect(label.bottom, lessThanOrEqualTo(402 - 8));

      await gesture.cancel();
      await tester.pump();
      expect(_dragMineSite(tester).dragSource, isNull);
    });

    testWidgets('a landscape dock drag clamps the ghost label on the first '
        'accepted move', (tester) async {
      final repository = CountingMiningSaveRepository();
      await repository.save(MiningSave.initial(nowUtc: _start));
      await pumpShell(
        tester,
        repository: repository,
        viewport: const Size(874, 402),
      );
      await _enterLanding(tester);

      final gesture = await tester.startGesture(
        tester.getCenter(find.byKey(const ValueKey<String>('b1'))),
        pointer: 112,
      );
      // This single move both accepts the drag and moves the avatar to the
      // top-right corner; the label must clamp from the avatar, not the down
      // point it started from.
      await gesture.moveTo(const Offset(868, 6));
      await tester.pump();
      await tester.pump();

      // The whole padded label box (not only its Text) stays inside the inset.
      final label = tester.getRect(
        find
            .ancestor(
              of: find.text('RELEASE TO PLACE, UPGRADE, OR MERGE'),
              matching: find.byType(Container),
            )
            .first,
      );
      expect(label.left, greaterThanOrEqualTo(8));
      expect(label.top, greaterThanOrEqualTo(8));
      expect(label.right, lessThanOrEqualTo(874 - 8));
      expect(label.bottom, lessThanOrEqualTo(402 - 8));

      await gesture.cancel();
      await tester.pump();
      expect(_dragMineSite(tester).dragSource, isNull);
    });

    testWidgets('an overflowing dock keeps both deltas in the first ghost '
        'label clamp', (tester) async {
      final repository = CountingMiningSaveRepository();
      await repository.save(MiningSave.initial(nowUtc: _start));
      await pumpShell(
        tester,
        repository: repository,
        viewport: const Size(640, 360),
      );
      await _enterLanding(tester);
      await tester.pump();
      expect(
        tester
            .widget<Draggable<MiningRigDragData>>(
              find.byKey(const ValueKey<String>('fleet-bay-drag-b1')),
            )
            .affinity,
        Axis.horizontal,
        reason: 'the dock actually overflows in this layout',
      );

      final gesture = await tester.startGesture(
        tester.getCenter(find.byKey(const ValueKey<String>('b1'))),
        pointer: 113,
      );
      // The fresh-site frame pins the maximum scroll, where a pointer at the
      // viewport top lands on a locked-band cell and its blocked copy would
      // replace the neutral ghost label this clamp test reads. Reset the
      // scroll so (500, 6) sits in the top clearance with no hovered cell.
      tester
          .state<ScrollableState>(
            find
                .descendant(
                  of: find.byKey(const Key('mining-grid-scroll')),
                  matching: find.byType(Scrollable),
                )
                .first,
          )
          .position
          .jumpTo(0);
      await tester.pump();
      // One sideways-start move that also pushes to the top: the avatar
      // follows both axes, so the clamp tracker must accumulate both.
      await gesture.moveTo(const Offset(500, 6));
      await tester.pump();
      await tester.pump();

      final label = tester.getRect(
        find
            .ancestor(
              of: find.text('RELEASE TO PLACE, UPGRADE, OR MERGE'),
              matching: find.byType(Container),
            )
            .first,
      );
      expect(label.left, greaterThanOrEqualTo(8));
      expect(label.top, greaterThanOrEqualTo(8));
      expect(label.right, lessThanOrEqualTo(640 - 8));
      expect(label.bottom, lessThanOrEqualTo(360 - 8));

      await gesture.cancel();
      await tester.pump();
      expect(_dragMineSite(tester).dragSource, isNull);
    });

    testWidgets('a same-frame rival builds no ghost and cannot move the '
        "owner's landscape label", (tester) async {
      final repository = CountingMiningSaveRepository();
      await repository.save(MiningSave.initial(nowUtc: _start));
      await pumpShell(
        tester,
        repository: repository,
        viewport: const Size(874, 402),
      );
      await _enterLanding(tester);
      final saves = repository.saveCount;

      final bay1 = tester.getCenter(find.byKey(const ValueKey<String>('b1')));
      final bay2 = tester.getCenter(find.byKey(const ValueKey<String>('b2')));
      final owner = await tester.startGesture(bay1, pointer: 121);
      await owner.moveBy(const Offset(0, -24));
      final rival = await tester.startGesture(bay2, pointer: 122);
      await rival.moveBy(const Offset(0, -24));
      await tester.pump();

      final source = _dragMineSite(tester).dragSource;
      expect(source, isNotNull);
      expect(source!.pointer, 121);
      expect(source.bayId, DockBayId.b1);
      expect(
        find.byKey(const Key('mining-rig-drag-ghost')),
        findsOneWidget,
        reason: 'the rejected rival never builds an avatar',
      );

      await owner.moveTo(const Offset(868, 6));
      await tester.pump();
      await tester.pump();
      final label = find.text('RELEASE TO PLACE, UPGRADE, OR MERGE');
      expect(label, findsOneWidget);
      final before = tester.getRect(label);

      // Moving the rejected finger must not feed the shared label notifier.
      await rival.moveTo(const Offset(400, 300));
      await tester.pump();
      expect(find.byKey(const Key('mining-rig-drag-ghost')), findsOneWidget);
      expect(_dragMineSite(tester).dragSource, same(source));
      expect(find.text('RELEASE TO PLACE, UPGRADE, OR MERGE'), findsOneWidget);
      expect(tester.getRect(label), before);

      await rival.cancel();
      await owner.cancel();
      await tester.pump();
      expect(_dragMineSite(tester).dragSource, isNull);
      expect(repository.saveCount, saves);
    });

    testWidgets('a resize across the overflow threshold keeps the recognizer '
        'mounted and the next drag works', (tester) async {
      final repository = CountingMiningSaveRepository();
      await repository.save(MiningSave.initial(nowUtc: _start));
      final effects = FakeBackgroundMusicPlayer();
      final audio = AudioManager(
        backgroundMusicPlayer: FakeBackgroundMusicPlayer(),
        soundEffectPlayer: effects,
      );
      addTearDown(audio.dispose);
      await pumpShell(
        tester,
        repository: repository,
        audioManager: audio,
        viewport: const Size(874, 402),
      );
      await _enterLanding(tester);
      expect(
        tester
            .widget<Draggable<MiningRigDragData>>(
              find.byKey(const ValueKey<String>('fleet-bay-drag-b1')),
            )
            .affinity,
        isNull,
        reason: 'the fitting landscape dock starts drags unrestricted',
      );

      final saves = repository.saveCount;
      final gesture = await tester.startGesture(
        tester.getCenter(find.byKey(const ValueKey<String>('b1'))),
        pointer: 103,
      );
      await tester.pump();
      await gesture.moveBy(const Offset(-40, 0));
      await tester.pump();
      final owner = _dragMineSite(tester).dragSource;
      expect(owner, isNotNull);
      final bayDrag = find.byKey(const ValueKey<String>('fleet-bay-drag-b1'));
      final wrapper = tester.element(bayDrag);

      // Crossing the threshold must not replace the live Draggable: its
      // onDragEnd is the only path that finalizes the shell session.
      tester.view.physicalSize = const Size(874, 300);
      await tester.pump();
      await tester.pump();
      expect(_dragMineSite(tester).dragSource, same(owner));
      expect(tester.element(bayDrag), same(wrapper));
      expect(
        tester.widget<Draggable<MiningRigDragData>>(bayDrag).affinity,
        isNull,
      );

      await gesture.moveTo(
        tester.getCenter(find.byKey(const Key('mining-cash-chip'))),
      );
      await tester.pump();
      await gesture.up();
      await tester.pump(const Duration(milliseconds: 300));
      expect(
        effects.playedAssets.where((path) => path == 'audio/reject.wav'),
        hasLength(1),
      );
      expect(repository.saveCount, saves);
      expect(_dragMineSite(tester).dragSource, isNull);

      // The deferred affinity swap ran once the drag ended, so the next drag
      // can start immediately.
      expect(
        tester.widget<Draggable<MiningRigDragData>>(bayDrag).affinity,
        Axis.horizontal,
      );
      expect(tester.element(bayDrag), isNot(same(wrapper)));

      final next = await tester.startGesture(
        tester.getCenter(find.byKey(const ValueKey<String>('b1'))),
        pointer: 104,
      );
      await next.moveBy(const Offset(-40, 0));
      await tester.pump();
      final nextOwner = _dragMineSite(tester).dragSource;
      expect(nextOwner, isNotNull);
      expect(nextOwner!.pointer, 104);
      await next.moveTo(tester.getCenter(find.byKey(const ValueKey('b2'))));
      await tester.pump();
      await next.up();
      await tester.pump(const Duration(milliseconds: 300));

      final state = shellHandles(tester).controller.state;
      expect(repository.saveCount, saves + 1);
      expect(state.docks[MiningPlanetId.homeworld]![DockBayId.b1], isNull);
      expect(state.docks[MiningPlanetId.homeworld]![DockBayId.b2], RigTier.t2);
    });

    testWidgets('a portrait-to-landscape release rejects once and every later '
        'action works', (tester) async {
      final repository = CountingMiningSaveRepository();
      await repository.save(MiningSave.initial(nowUtc: _start));
      final effects = FakeBackgroundMusicPlayer();
      final audio = AudioManager(
        backgroundMusicPlayer: FakeBackgroundMusicPlayer(),
        soundEffectPlayer: effects,
      );
      addTearDown(audio.dispose);
      await pumpShell(tester, repository: repository, audioManager: audio);
      await _enterLanding(tester);
      final saves = repository.saveCount;

      final gesture = await tester.startGesture(
        tester.getCenter(find.byKey(const ValueKey<String>('b1'))),
        pointer: 141,
      );
      await tester.pump();
      await gesture.moveBy(const Offset(0, -24));
      await tester.pump();
      final source = _dragMineSite(tester).dragSource;
      expect(source, isNotNull);
      expect(source!.bayId, DockBayId.b1);

      // Portrait -> landscape swaps the two dock layouts, unmounting the
      // source Draggable so its onDragEnd can never consume the session.
      tester.view.physicalSize = const Size(874, 402);
      await tester.pump();
      await tester.pump();
      expect(_dragMineSite(tester).dragSource, same(source));
      expect(
        find.byKey(const ValueKey<String>('fleet-bay-drag-b1')),
        findsOneWidget,
        reason: 'the landscape dock mounted a fresh source',
      );

      // The outside release happens with no target callback for the disposed
      // source, so the shell pointer-up finalizer rejects once.
      await gesture.up();
      await tester.pump(const Duration(milliseconds: 300));
      expect(_dragMineSite(tester).dragSource, isNull);
      expect(find.byKey(const Key('mining-rig-drag-ghost')), findsNothing);
      expect(
        effects.playedAssets.where((path) => path == 'audio/reject.wav'),
        hasLength(1),
        reason: 'an outside release after rotation still rejects once',
      );
      expect(find.text('Drop on a highlighted target.'), findsOneWidget);
      expect(repository.saveCount, saves);

      // The site is not locked: Spawn and a fresh drag both work.
      await tester.tap(find.byKey(const Key('fleet-dock-spawn')));
      await tester.pump(const Duration(milliseconds: 300));
      var state = shellHandles(tester).controller.state;
      expect(state.cash, 75);
      expect(state.docks[MiningPlanetId.homeworld]![DockBayId.b3], RigTier.t1);
      expect(repository.saveCount, saves + 1);

      final next = await tester.startGesture(
        tester.getCenter(find.byKey(const ValueKey<String>('b1'))),
        pointer: 142,
      );
      await tester.pump();
      await next.moveBy(const Offset(0, -24));
      await tester.pump();
      expect(_dragMineSite(tester).dragSource, isNotNull);
      await next.moveTo(
        tester.getCenter(find.byKey(const ValueKey<String>('b2'))),
      );
      await tester.pump();
      await next.up();
      await tester.pump(const Duration(milliseconds: 300));

      state = shellHandles(tester).controller.state;
      expect(repository.saveCount, saves + 2);
      expect(state.docks[MiningPlanetId.homeworld]![DockBayId.b1], isNull);
      expect(state.docks[MiningPlanetId.homeworld]![DockBayId.b2], RigTier.t2);
    });

    testWidgets('navigation during a drag hides its ghost before the source '
        'pointer lifts and a new site drag can start', (tester) async {
      final repository = CountingMiningSaveRepository();
      await repository.save(MiningSave.initial(nowUtc: _start));
      final effects = FakeBackgroundMusicPlayer();
      final audio = AudioManager(
        backgroundMusicPlayer: FakeBackgroundMusicPlayer(),
        soundEffectPlayer: effects,
      );
      addTearDown(audio.dispose);
      await pumpShell(tester, repository: repository, audioManager: audio);
      await _enterLanding(tester);
      final saves = repository.saveCount;

      final first = await tester.startGesture(
        tester.getCenter(find.byKey(const ValueKey<String>('b1'))),
        pointer: 151,
      );
      await tester.pump();
      await first.moveBy(const Offset(0, -24));
      await tester.pump();
      expect(_dragMineSite(tester).dragSource, isNotNull);
      expect(find.byKey(const Key('mining-rig-drag-ghost')), findsOneWidget);

      // A second finger leaves for the Site Deck while the first stays down.
      final back = await tester.startGesture(
        tester.getCenter(find.byKey(const Key('mine-site-back'))),
        pointer: 152,
      );
      await back.up();
      await tester.pump();
      await tester.pump();
      expect(find.byType(MineSiteScreen), findsNothing);
      expect(
        find.byKey(const Key('mining-rig-drag-ghost')),
        findsNothing,
        reason: 'the forced cancellation hides the matching root avatar',
      );
      expect(
        effects.playedAssets.where((path) => path == 'audio/reject.wav'),
        isEmpty,
      );
      expect(repository.saveCount, saves);

      // Re-enter and start a fresh drag while the old finger is still down.
      await _enterLanding(tester);
      final fresh = await tester.startGesture(
        tester.getCenter(find.byKey(const ValueKey<String>('b1'))),
        pointer: 153,
      );
      await tester.pump();
      await fresh.moveBy(const Offset(0, -24));
      await tester.pump();
      final second = _dragMineSite(tester).dragSource;
      expect(second, isNotNull);
      expect(second!.pointer, 153);
      expect(
        find.byKey(const Key('mining-rig-drag-ghost')),
        findsOneWidget,
        reason: 'the superseded avatar stays hidden',
      );

      // Lifting the old finger must not clear or dispatch the new session.
      await first.up();
      await tester.pump();
      expect(_dragMineSite(tester).dragSource, same(second));

      final target = await _revealGridCell(tester, _freeLandingDeployCell);
      await fresh.moveTo(target);
      await tester.pump();
      await fresh.up();
      await tester.pump(const Duration(milliseconds: 300));
      expect(repository.saveCount, saves + 1);
      expect(
        shellHandles(
          tester,
        ).controller.state.sites[MiningSiteId.landingBasin]!.rigPlacements,
        [MiningRigPlacement(tier: RigTier.t1, cell: _freeLandingDeployCell)],
      );
    });

    testWidgets('a portrait bay hover carries the full merge hint above the '
        'art, which covers the dock hint row', (tester) async {
      final repository = CountingMiningSaveRepository();
      await repository.save(MiningSave.initial(nowUtc: _start));
      await pumpShell(
        tester,
        repository: repository,
        viewport: const Size(412, 915),
      );
      await _enterLanding(tester);

      final target = await _revealGridCell(tester, _freeLandingDeployCell);
      final gesture = await tester.startGesture(
        tester.getCenter(find.byKey(const ValueKey<String>('b1'))),
        pointer: 161,
      );
      await tester.pump();
      await gesture.moveBy(const Offset(0, -24));
      await tester.pump();

      final ghost = find.byKey(const Key('mining-rig-drag-ghost'));
      final art = find.descendant(of: ghost, matching: find.byType(Image));
      final copy = find.text('RELEASE TO MERGE · T1 + T1 → T2');
      final ghostCopy = find.descendant(of: ghost, matching: copy);

      // Over the map the dock's own hint row carries the copy alone.
      await gesture.moveTo(target);
      await tester.pump();
      expect(ghostCopy, findsNothing);

      // Over a bay the art sits on the dock's hint row, so the ghost carries
      // the copy above the art and the →T2 tail stays readable.
      await gesture.moveTo(
        tester.getCenter(find.byKey(const ValueKey<String>('b2'))),
      );
      await tester.pump();
      expect(
        tester.widget<Text>(find.byKey(const Key('fleet-dock-hint'))).data,
        'RELEASE TO MERGE · T1 + T1 → T2',
      );
      expect(ghostCopy, findsOneWidget);
      expect(
        tester.getRect(ghostCopy).bottom,
        lessThanOrEqualTo(tester.getRect(art).top),
      );

      await gesture.cancel();
      await tester.pump();
      expect(_dragMineSite(tester).dragSource, isNull);
    });

    testWidgets('a second-finger dock scroll keeps the owner\'s grid hover and '
        'release copy', (tester) async {
      final repository = CountingMiningSaveRepository();
      await repository.save(MiningSave.initial(nowUtc: _start));
      await pumpShell(
        tester,
        repository: repository,
        viewport: const Size(640, 360),
      );
      await _enterLanding(tester);
      // The measured overflow lands in a post-frame setState, then rebuilds.
      await tester.pump();
      expect(
        tester
            .widget<Draggable<MiningRigDragData>>(
              find.byKey(const ValueKey<String>('fleet-bay-drag-b1')),
            )
            .affinity,
        Axis.horizontal,
      );

      final target = await _revealGridCell(tester, _freeLandingDeployCell);
      final saves = repository.saveCount;
      final owner = await tester.startGesture(
        tester.getCenter(find.byKey(const ValueKey<String>('b1'))),
        pointer: 171,
      );
      await tester.pump();
      await owner.moveBy(const Offset(-40, 0));
      await tester.pump();
      await owner.moveTo(target);
      await tester.pump();

      final screen = tester.state<MineSiteScreenState>(
        find.byType(MineSiteScreen),
      );
      expect(screen.hoveredCell, _freeLandingDeployCell);
      expect(screen.hoveredBayId, isNull);
      final copy = screen.dragReleaseHint;
      expect(copy, startsWith('RELEASE TO PLACE'));

      // A second finger scrolls the overflowing dock. Only the bay channel is
      // invalidated; the owner's grid hover and copy survive.
      final dockScroll = tester
          .state<ScrollableState>(
            find
                .descendant(
                  of: find.byKey(const Key('fleet-dock')),
                  matching: find.byType(Scrollable),
                )
                .first,
          )
          .position;
      final pixels = dockScroll.pixels;
      final scroll = await tester.startGesture(
        tester.getCenter(find.byKey(const Key('fleet-dock-spawn'))),
        pointer: 172,
      );
      // The reversed dock scrolls toward its earlier content on a downward
      // drag; two moves clear the slop before the extent clamps.
      await scroll.moveBy(const Offset(0, 20));
      await tester.pump();
      await scroll.moveBy(const Offset(0, 20));
      await tester.pump();
      expect(dockScroll.pixels, isNot(pixels));
      expect(screen.hoveredCell, _freeLandingDeployCell);
      expect(screen.hoveredBayId, isNull);
      expect(screen.dragReleaseHint, copy);
      expect(
        tester.widget<MiningGridMap>(find.byType(MiningGridMap)).hoveredCell,
        _freeLandingDeployCell,
      );
      await scroll.up();
      await tester.pump();

      // The preserved hover still describes the real drop.
      await owner.moveTo(target);
      await tester.pump();
      await owner.up();
      await tester.pump(const Duration(milliseconds: 300));
      expect(repository.saveCount, saves + 1);
      expect(
        shellHandles(
          tester,
        ).controller.state.sites[MiningSiteId.landingBasin]!.rigPlacements,
        [MiningRigPlacement(tier: RigTier.t1, cell: _freeLandingDeployCell)],
      );
      expect(_dragMineSite(tester).dragSource, isNull);
    });

    testWidgets('a drag survives a tick and an off-centre grab lands the '
        'exact scaled and scrolled cell', (tester) async {
      final clock = TestClock(_start);
      final repository = CountingMiningSaveRepository();
      await repository.save(MiningSave.initial(nowUtc: _start));
      await pumpShell(tester, repository: repository, clock: clock);
      await _enterLanding(tester);
      final target = await _revealGridCell(tester, _freeLandingDeployCell);
      final surface = tester.getRect(
        find.byKey(const Key('mining-grid-surface')),
      );
      expect(
        surface.width / miningGridSceneWidth,
        lessThan(1),
        reason: 'portrait 360dp scales the 672dp scene down',
      );
      expect(_mapScrollPosition(tester).pixels, greaterThan(0));
      final saves = repository.saveCount;

      final gesture = await tester.startGesture(
        tester.getTopLeft(find.byKey(const ValueKey<String>('b1'))) +
            const Offset(7, 7),
        pointer: 73,
      );
      await tester.pump();
      await gesture.moveBy(const Offset(0, -20));
      await tester.pump();
      await gesture.moveTo(target);
      await tester.pump();
      final source = _dragMineSite(tester).dragSource;
      expect(source, isNotNull);

      await pumpMiningTick(tester, clock);
      expect(_dragMineSite(tester).dragSource, same(source));

      await gesture.up();
      await tester.pump(const Duration(milliseconds: 300));
      expect(repository.saveCount, saves + 1);
      expect(
        shellHandles(
          tester,
        ).controller.state.sites[MiningSiteId.landingBasin]!.rigPlacements,
        [MiningRigPlacement(tier: RigTier.t1, cell: _freeLandingDeployCell)],
      );
    });

    testWidgets('system cancellation over a valid target is silent; a real '
        'outside release rejects once', (tester) async {
      final repository = CountingMiningSaveRepository();
      await repository.save(MiningSave.initial(nowUtc: _start));
      final effects = FakeBackgroundMusicPlayer();
      final audio = AudioManager(
        backgroundMusicPlayer: FakeBackgroundMusicPlayer(),
        soundEffectPlayer: effects,
      );
      addTearDown(audio.dispose);
      await pumpShell(tester, repository: repository, audioManager: audio);
      await _enterLanding(tester);
      final target = await _revealGridCell(tester, _freeLandingDeployCell);
      final saves = repository.saveCount;

      final cancelled = await tester.startGesture(
        tester.getCenter(find.byKey(const ValueKey<String>('b1'))),
        pointer: 74,
      );
      await tester.pump();
      await cancelled.moveTo(target);
      await tester.pump();
      expect(_dragMineSite(tester).dragSource, isNotNull);
      await cancelled.cancel();
      await tester.pump();
      expect(_dragMineSite(tester).dragSource, isNull);
      expect(
        effects.playedAssets.where((path) => path == 'audio/reject.wav'),
        isEmpty,
      );
      expect(repository.saveCount, saves);

      final outside = await tester.startGesture(
        tester.getCenter(find.byKey(const ValueKey<String>('b1'))),
        pointer: 75,
      );
      await tester.pump();
      await outside.moveBy(const Offset(0, -20));
      await tester.pump();
      await outside.moveTo(
        tester.getCenter(find.byKey(const Key('mining-cash-chip'))),
      );
      await tester.pump();
      await outside.up();
      await tester.pump(const Duration(milliseconds: 300));
      expect(
        effects.playedAssets.where((path) => path == 'audio/reject.wav'),
        hasLength(1),
      );
      expect(repository.saveCount, saves);
      expect(_dragMineSite(tester).dragSource, isNull);
    });

    testWidgets('a declined pre-repaint avatar rolls the shell claim back '
        'silently', (tester) async {
      final repository = CountingMiningSaveRepository();
      await repository.save(_dragTierState());
      final effects = FakeBackgroundMusicPlayer();
      final audio = AudioManager(
        backgroundMusicPlayer: FakeBackgroundMusicPlayer(),
        soundEffectPlayer: effects,
      );
      addTearDown(audio.dispose);
      await pumpShell(tester, repository: repository, audioManager: audio);
      await _enterLanding(tester);
      final point = await _revealGridCell(tester, landingRigCell);
      final saves = repository.saveCount;

      // The placed finger waits on its long-press timer while a dock drag owns
      // the shell.
      final placed = await tester.startGesture(point, pointer: 141);
      final dock = await tester.startGesture(
        tester.getCenter(find.byKey(const ValueKey<String>('b1'))),
        pointer: 142,
      );
      await dock.moveBy(const Offset(0, -24));
      await tester.pump();
      expect(_dragMineSite(tester).dragSource, isNotNull);

      // The dock is cancelled, and the placed timer fires before the repaint
      // that re-enables its avatar: the framework declines the new avatar but
      // the shell already accepted the claim.
      await dock.cancel();
      await tester.binding.delayed(const Duration(milliseconds: 600));
      await tester.pump();
      await tester.pump();

      expect(_dragMineSite(tester).dragSource, isNull);
      expect(find.byKey(const Key('mining-rig-drag-ghost')), findsNothing);
      expect(repository.saveCount, saves);
      expect(
        effects.playedAssets.where((path) => path == 'audio/reject.wav'),
        isEmpty,
        reason: 'the rollback is silent',
      );
      expect(find.text('Drop on a highlighted target.'), findsNothing);

      // The next real drag still works.
      await placed.up();
      await tester.pump();
      final again = await tester.startGesture(point, pointer: 143);
      await tester.pump(const Duration(milliseconds: 600));
      expect(_dragMineSite(tester).dragSource, isNotNull);
      await again.cancel();
      await tester.pump();
      expect(_dragMineSite(tester).dragSource, isNull);
    });

    testWidgets('a legal per-rig semantics move persists once even with a '
        'full dock', (tester) async {
      final handle = tester.ensureSemantics();
      final base = deployedLandingState(_start);
      final repository = CountingMiningSaveRepository();
      await repository.save(
        base.copyWith(
          docks: {
            ...base.docks,
            MiningPlanetId.homeworld: {
              for (final bay in DockBayId.values) bay: RigTier.t1,
            },
          },
        ),
      );
      await pumpShell(tester, repository: repository);
      await _enterLanding(tester);
      final source = landingRigCell;
      await _revealGridCell(tester, source);
      final view = _dragMineSite(tester).view;
      expect(
        view.rigAt(source)!.canRecall,
        isFalse,
        reason: 'the full dock blocks recall',
      );
      final moves = view.firstMoveCellByDeposit[source]!;
      expect(moves, isNotEmpty);
      final rigNodeFinder = find.byKey(
        Key('mining-rig-action-${source.x}-${source.y}'),
      );
      final rigNode = tester.widget<Semantics>(
        find
            .descendant(of: rigNodeFinder, matching: find.byType(Semantics))
            .first,
      );
      expect(
        rigNode.properties.enabled,
        isTrue,
        reason: 'a legal move keeps the node enabled when recall is blocked',
      );
      final labels = rigNode.properties.customSemanticsActions!.keys
          .map((action) => action.label)
          .toList();
      final expectedLabels = [
        for (final deposit in moves.keys) _moveActionLabel(deposit),
      ];
      expect(labels, unorderedEquals(expectedLabels));
      expect(labels, hasLength(expectedLabels.toSet().length));
      final ownDeposit = view.rigAt(source)!.target;
      expect(
        labels,
        isNot(contains(_moveActionLabel(ownDeposit))),
        reason: 'same-deposit relocation adds no gameplay-value action',
      );

      final saveCount = repository.saveCount;
      final deposit = moves.keys.first;
      final target = moves[deposit]!;
      final semanticsNode = tester.getSemantics(rigNodeFinder);
      semanticsNode.owner!.performAction(
        semanticsNode.id,
        SemanticsAction.customAction,
        CustomSemanticsAction.getIdentifier(
          CustomSemanticsAction(label: _moveActionLabel(deposit)),
        ),
      );
      await tester.pump(const Duration(milliseconds: 300));

      expect(repository.saveCount, saveCount + 1);
      expect(
        shellHandles(
          tester,
        ).controller.state.sites[MiningSiteId.landingBasin]!.rigPlacements,
        [MiningRigPlacement(tier: RigTier.t1, cell: target)],
      );
      expect(find.text('Rig moved.'), findsOneWidget);

      // A stale captured action revalidates against fresh state: the captured
      // source is gone, so it rejects without a second save.
      final afterMove = repository.saveCount;
      final staleAction =
          rigNode.properties.customSemanticsActions!.values.first;
      staleAction();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Grid cell is empty.'), findsOneWidget);
      expect(repository.saveCount, afterMove);
      handle.dispose();
    });

    testWidgets('a stale per-rig semantics move cannot fire after a dock '
        'selection', (tester) async {
      final repository = CountingMiningSaveRepository();
      await repository.save(deployedLandingState(_start));
      await pumpShell(tester, repository: repository);
      await _enterLanding(tester);
      final source = landingRigCell;
      await _revealGridCell(tester, source);
      final rigNodeFinder = find.byKey(
        Key('mining-rig-action-${source.x}-${source.y}'),
      );
      final rigNode = tester.widget<Semantics>(
        find
            .descendant(of: rigNodeFinder, matching: find.byType(Semantics))
            .first,
      );
      final staleAction =
          rigNode.properties.customSemanticsActions!.entries.first.value;

      await _selectBay(tester, DockBayId.b2);
      expect(_dragMineSite(tester).view.selectedBayId, DockBayId.b2);
      final saveCount = repository.saveCount;
      staleAction();
      await tester.pump(const Duration(milliseconds: 300));

      expect(repository.saveCount, saveCount);
      expect(
        shellHandles(
          tester,
        ).controller.state.sites[MiningSiteId.landingBasin]!.rigPlacements,
        [MiningRigPlacement(tier: RigTier.t1, cell: source)],
      );
      expect(find.text('Rig moved.'), findsNothing);
    });

    testWidgets('a legal per-rig semantics merge persists once', (
      tester,
    ) async {
      final repository = CountingMiningSaveRepository();
      final source = landingRigCell;
      const target = MiningGridCell(2, 19);
      await repository.save(
        _landingRigsState([
          MiningRigPlacement(tier: RigTier.t2, cell: source),
          const MiningRigPlacement(tier: RigTier.t2, cell: target),
        ]),
      );
      await pumpShell(tester, repository: repository);
      await _enterLanding(tester);
      await _revealGridCell(tester, source);
      final rigNodeFinder = find.byKey(
        Key('mining-rig-action-${source.x}-${source.y}'),
      );
      final rigNode = tester.widget<Semantics>(
        find
            .descendant(of: rigNodeFinder, matching: find.byType(Semantics))
            .first,
      );
      final mergeAction = rigNode.properties.customSemanticsActions!.entries
          .singleWhere(
            (entry) => entry.key.label == 'Merge with T2 rig on Pockets 2',
          );

      final saves = repository.saveCount;
      mergeAction.value();
      await tester.binding.idle();
      await tester.pump(const Duration(milliseconds: 100));

      expect(repository.saveCount, saves + 1);
      expect(
        shellHandles(
          tester,
        ).controller.state.sites[MiningSiteId.landingBasin]!.rigPlacements,
        [const MiningRigPlacement(tier: RigTier.t3, cell: target)],
      );
      expect(find.text('Rigs merged.'), findsOneWidget);
    });

    testWidgets('a stale announced move rejects when a different-tier rig '
        'took its target', (tester) async {
      final repository = CountingMiningSaveRepository();
      final source = landingRigCell;
      const mover = MiningGridCell(4, 19);
      const destination = MiningGridCell(2, 19);
      await repository.save(
        _landingRigsState([
          MiningRigPlacement(tier: RigTier.t1, cell: source),
          const MiningRigPlacement(tier: RigTier.t2, cell: mover),
        ]),
      );
      await pumpShell(tester, repository: repository);
      await _enterLanding(tester);
      await _revealGridCell(tester, source);
      final view = _dragMineSite(tester).view;
      expect(
        view.firstMoveCellByDeposit[source]!.entries
            .singleWhere(
              (entry) => _moveActionLabel(entry.key) == 'Move to Pockets 2',
            )
            .value,
        destination,
      );
      final rigNodeFinder = find.byKey(
        Key('mining-rig-action-${source.x}-${source.y}'),
      );
      final rigNode = tester.widget<Semantics>(
        find
            .descendant(of: rigNodeFinder, matching: find.byType(Semantics))
            .first,
      );
      final staleAction = rigNode.properties.customSemanticsActions!.entries
          .singleWhere((entry) => entry.key.label == 'Move to Pockets 2')
          .value;

      final moved = await shellHandles(
        tester,
      ).controller.moveRig(MiningSiteId.landingBasin, mover, destination);
      expect(moved.isSuccess, isTrue);
      await tester.pump();
      final saves = repository.saveCount;

      staleAction();
      expect(
        shellHandles(tester).controller.isBusy,
        isFalse,
        reason: 'a stale announced move must reject before any controller call',
      );
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('Grid cell is already occupied.'), findsOneWidget);
      expect(repository.saveCount, saves);
      expect(
        shellHandles(
          tester,
        ).controller.state.sites[MiningSiteId.landingBasin]!.rigPlacements,
        [
          MiningRigPlacement(tier: RigTier.t1, cell: source),
          const MiningRigPlacement(tier: RigTier.t2, cell: destination),
        ],
      );
    });

    testWidgets('a stale announced merge rejects when its target moved away', (
      tester,
    ) async {
      final repository = CountingMiningSaveRepository();
      final site = MiningContentRegistry.stellarMining().site(
        MiningSiteId.landingBasin,
      );
      final source = site.perimeterCellsByDeposit[site.deposits.last]!.first;
      final lode = site.deposits.firstWhere((deposit) => deposit.size == 3);
      final target = site.perimeterCellsByDeposit[lode]!.first;
      final pocket = site.deposits.firstWhere((deposit) => deposit.size == 1);
      final newTargetCell = site.perimeterCellsByDeposit[pocket]!.first;
      await repository.save(
        _landingRigsState([
          MiningRigPlacement(tier: RigTier.t3, cell: source),
          MiningRigPlacement(tier: RigTier.t3, cell: target),
        ], cargo: 8000),
      );
      await pumpShell(tester, repository: repository);
      await _enterLanding(tester);
      await _revealGridCell(tester, source);
      final rigNodeFinder = find.byKey(
        Key('mining-rig-action-${source.x}-${source.y}'),
      );
      final rigNode = tester.widget<Semantics>(
        find
            .descendant(of: rigNodeFinder, matching: find.byType(Semantics))
            .first,
      );
      final staleAction = rigNode.properties.customSemanticsActions!.entries
          .singleWhere(
            (entry) =>
                entry.key.label?.startsWith('Merge with T3 rig') ?? false,
          )
          .value;

      final moved = await shellHandles(
        tester,
      ).controller.moveRig(MiningSiteId.landingBasin, target, newTargetCell);
      expect(moved.isSuccess, isTrue);
      await tester.pump();
      final saves = repository.saveCount;

      staleAction();
      expect(
        shellHandles(tester).controller.isBusy,
        isFalse,
        reason:
            'a stale announced merge must reject before any controller call',
      );
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('Grid cell is empty.'), findsOneWidget);
      expect(repository.saveCount, saves);
      expect(
        shellHandles(
          tester,
        ).controller.state.sites[MiningSiteId.landingBasin]!.rigPlacements,
        [
          MiningRigPlacement(tier: RigTier.t3, cell: source),
          MiningRigPlacement(tier: RigTier.t3, cell: newTargetCell),
        ],
      );
    });

    testWidgets('a dock drag projects its own bay over the tap selection', (
      tester,
    ) async {
      final repository = CountingMiningSaveRepository();
      await repository.save(_dragTierState());
      await pumpShell(tester, repository: repository);
      await _enterLanding(tester);

      // The tap selection is a T2 bay with a matching placed rig; it would
      // make that rig upgradeable if the drag projection leaked it through.
      await _selectBay(tester, DockBayId.b1);
      expect(
        _dragMineSite(tester).view.upgradeableCells,
        contains(landingRigCell),
      );

      final source = _dragDockSource(tester, bay: DockBayId.b2);
      await _dragBegin(tester, source);
      final screen = _dragMineSite(tester);

      expect(screen.dragSource, same(source));
      expect(screen.view.selectedBayId, DockBayId.b2);
      expect(screen.fleetDock.selectedBayId, DockBayId.b2);
      expect(screen.fleetDock.bay(DockBayId.b1).isSelected, isFalse);
      expect(screen.fleetDock.bay(DockBayId.b2).isSelected, isTrue);
      expect(screen.fleetDock.dockHint, 'DEPLOY · UPGRADE · MERGE');
      expect(screen.view.upgradeableCells, isEmpty);
      expect(screen.view.deployableCells, isNotEmpty);

      // Silent completion restores the untouched tap selection.
      screen.onDragEnd!(source);
      await tester.pump();
      expect(_dragMineSite(tester).dragSource, isNull);
      expect(_dragMineSite(tester).fleetDock.selectedBayId, DockBayId.b1);
      expect(
        _dragMineSite(tester).view.upgradeableCells,
        contains(landingRigCell),
      );
    });

    testWidgets('a placed drag projects no bay selection or dock highlights', (
      tester,
    ) async {
      final repository = CountingMiningSaveRepository();
      await repository.save(_dragTierState());
      await pumpShell(tester, repository: repository);
      await _enterLanding(tester);

      await _selectBay(tester, DockBayId.b1);
      final source = _dragPlacedSource(tester, landingRigCell);
      await _dragBegin(tester, source);
      final screen = _dragMineSite(tester);

      expect(screen.dragSource, same(source));
      expect(screen.view.movingFrom, landingRigCell);
      expect(screen.view.selectedBayId, isNull);
      expect(screen.view.selectedRig, isNull);
      expect(screen.fleetDock.selectedBayId, isNull);
      expect(screen.fleetDock.bay(DockBayId.b1).isSelected, isFalse);
      expect(screen.fleetDock.dockHint, 'TAP A RIG, THEN A HIGHLIGHTED CELL');
      expect(screen.view.deployableCells, isEmpty);
      expect(screen.view.upgradeableCells, isEmpty);
    });

    testWidgets('a dock drop deploys once and cleans up its source bay', (
      tester,
    ) async {
      final repository = CountingMiningSaveRepository();
      await repository.save(MiningSave.initial(nowUtc: _start));
      await pumpShell(tester, repository: repository);
      await _enterLanding(tester);
      final saves = repository.saveCount;
      expect(_dragMineSite(tester).fleetDock.selectedBayId, isNull);

      final source = _dragDockSource(tester);
      await _dragBegin(tester, source);
      expect(
        _dragMineSite(tester).fleetDock.selectedBayId,
        DockBayId.b1,
        reason: 'the dock source projects its own bay while unselected',
      );
      expect(
        _dragMineSite(tester).fleetDock.bay(DockBayId.b2).isSelected,
        isFalse,
      );
      await _dragDropCell(tester, source, _freeLandingDeployCell);

      final state = shellHandles(tester).controller.state;
      expect(repository.saveCount, saves + 1);
      expect(state.docks[MiningPlanetId.homeworld]![DockBayId.b1], isNull);
      expect(state.sites[MiningSiteId.landingBasin]!.rigPlacements, [
        MiningRigPlacement(tier: RigTier.t1, cell: _freeLandingDeployCell),
      ]);
      expect(find.text('Rig deployed.'), findsOneWidget);
      expect(_dragMineSite(tester).dragSource, isNull);
      expect(_dragMineSite(tester).fleetDock.selectedBayId, isNull);
    });

    testWidgets('a dock drop merges into the target bay and selects it', (
      tester,
    ) async {
      final repository = CountingMiningSaveRepository();
      await repository.save(MiningSave.initial(nowUtc: _start));
      await pumpShell(tester, repository: repository);
      await _enterLanding(tester);

      final source = _dragDockSource(tester);
      await _dragBegin(tester, source);
      await _dragDropBay(tester, source, DockBayId.b2);

      final state = shellHandles(tester).controller.state;
      expect(state.docks[MiningPlanetId.homeworld]![DockBayId.b1], isNull);
      expect(state.docks[MiningPlanetId.homeworld]![DockBayId.b2], RigTier.t2);
      expect(find.text('Rigs merged.'), findsOneWidget);
      expect(_dragMineSite(tester).fleetDock.selectedBayId, DockBayId.b2);
    });

    testWidgets('a dock drop upgrades the matching placed rig and clears '
        'the consumed selection', (tester) async {
      final base = deployedLandingState(_start);
      final repository = CountingMiningSaveRepository();
      await repository.save(
        base.copyWith(
          docks: {
            ...base.docks,
            MiningPlanetId.homeworld: {
              ...base.docks[MiningPlanetId.homeworld]!,
              DockBayId.b1: RigTier.t1,
            },
          },
        ),
      );
      await pumpShell(tester, repository: repository);
      await _enterLanding(tester);
      await _selectBay(tester, DockBayId.b1);

      final source = _dragDockSource(tester);
      await _dragBegin(tester, source);
      await _dragDropCell(tester, source, landingRigCell);

      final state = shellHandles(tester).controller.state;
      expect(
        state.sites[MiningSiteId.landingBasin]!.rigPlacements.single,
        MiningRigPlacement(tier: RigTier.t2, cell: landingRigCell),
      );
      expect(state.docks[MiningPlanetId.homeworld]![DockBayId.b1], isNull);
      expect(find.text('Rig upgraded.'), findsOneWidget);
      expect(_dragMineSite(tester).fleetDock.selectedBayId, isNull);
    });

    testWidgets('a placed drop moves the rig and keeps an unrelated bay '
        'selection', (tester) async {
      final repository = CountingMiningSaveRepository();
      await repository.save(deployedLandingState(_start));
      await pumpShell(tester, repository: repository);
      await _enterLanding(tester);
      await _selectBay(tester, DockBayId.b2);
      final target = _dragMineSite(
        tester,
      ).view.movableCellsByRig[landingRigCell]!.first;

      final source = _dragPlacedSource(tester, landingRigCell);
      await _dragBegin(tester, source);
      await _dragDropCell(tester, source, target);

      final state = shellHandles(tester).controller.state;
      expect(state.sites[MiningSiteId.landingBasin]!.rigPlacements, [
        MiningRigPlacement(tier: RigTier.t1, cell: target),
      ]);
      expect(state.docks[MiningPlanetId.homeworld]![DockBayId.b2], RigTier.t1);
      expect(find.text('Rig moved.'), findsOneWidget);
      expect(_dragMineSite(tester).fleetDock.selectedBayId, DockBayId.b2);
    });

    testWidgets('a placed drop on any bay recalls to the first empty bay', (
      tester,
    ) async {
      final repository = CountingMiningSaveRepository();
      await repository.save(deployedLandingState(_start));
      await pumpShell(tester, repository: repository);
      await _enterLanding(tester);
      await _selectBay(tester, DockBayId.b2);

      final source = _dragPlacedSource(tester, landingRigCell);
      await _dragBegin(tester, source);
      await _dragDropBay(tester, source, DockBayId.b2);

      final state = shellHandles(tester).controller.state;
      expect(state.sites[MiningSiteId.landingBasin]!.rigPlacements, isEmpty);
      expect(state.docks[MiningPlanetId.homeworld]![DockBayId.b1], RigTier.t1);
      expect(state.docks[MiningPlanetId.homeworld]![DockBayId.b2], RigTier.t1);
      expect(find.text('Rig recalled.'), findsOneWidget);
      expect(_dragMineSite(tester).fleetDock.selectedBayId, DockBayId.b2);
    });

    testWidgets('invalid drops reject once without calling the controller', (
      tester,
    ) async {
      // No exhaustion history: the seam band stays locked at pocket depth.
      final base = MiningSave.initial(nowUtc: _start);
      final state = base.copyWith(
        docks: {
          ...base.docks,
          MiningPlanetId.homeworld: {
            ...base.docks[MiningPlanetId.homeworld]!,
            DockBayId.b1: RigTier.t1,
          },
        },
        sites: {
          ...base.sites,
          MiningSiteId.landingBasin: base.sites[MiningSiteId.landingBasin]!
              .copyWith(
                rigPlacements: [
                  MiningRigPlacement(tier: RigTier.t2, cell: landingRigCell),
                ],
              ),
        },
      );
      final repository = CountingMiningSaveRepository();
      await repository.save(state);
      final effects = FakeBackgroundMusicPlayer();
      final audio = AudioManager(
        backgroundMusicPlayer: FakeBackgroundMusicPlayer(),
        soundEffectPlayer: effects,
      );
      addTearDown(audio.dispose);
      await pumpShell(tester, repository: repository, audioManager: audio);
      await _enterLanding(tester);
      final saves = repository.saveCount;
      final site = MiningContentRegistry.stellarMining().site(
        MiningSiteId.landingBasin,
      );
      final lockedCell = site
          .perimeterCellsByDeposit[site.deposits.firstWhere(
            (deposit) => deposit.size == 2,
          )]!
          .first;

      // Wrong tier onto a placed rig: the target's upgrade is blocked.
      final wrongTier = _dragDockSource(tester);
      await _dragBegin(tester, wrongTier);
      await _dragDropCell(tester, wrongTier, landingRigCell);
      expect(find.text('Rigs must be the same tier.'), findsOneWidget);

      // Same-cell move and a locked-band destination.
      final sameCell = _dragPlacedSource(tester, landingRigCell);
      await _dragBegin(tester, sameCell);
      await _dragDropCell(tester, sameCell, landingRigCell);
      expect(find.text('Choose a different grid cell.'), findsOneWidget);

      final locked = _dragPlacedSource(tester, landingRigCell);
      await _dragBegin(tester, locked);
      await _dragDropCell(tester, locked, lockedCell);
      expect(
        find.descendant(
          of: _resultPanel,
          matching: find.textContaining('Exhaust 2 pockets'),
        ),
        findsOneWidget,
      );

      expect(repository.saveCount, saves);
      expect(
        shellHandles(
          tester,
        ).controller.state.sites[MiningSiteId.landingBasin]!.rigPlacements,
        [MiningRigPlacement(tier: RigTier.t2, cell: landingRigCell)],
      );
      expect(_dragMineSite(tester).dragSource, isNull);
      expect(
        effects.playedAssets.where((path) => path == 'audio/reject.wav'),
        hasLength(3),
      );
      expect(_dragMineSite(tester).mergeReward, isNull);
      expect(
        effects.playedAssets.where((path) => path == 'audio/merge.wav'),
        isEmpty,
      );
    });

    testWidgets('a dock rig released on an empty bay cancels quietly', (
      tester,
    ) async {
      final repository = CountingMiningSaveRepository();
      await repository.save(MiningSave.initial(nowUtc: _start));
      final effects = FakeBackgroundMusicPlayer();
      final audio = AudioManager(
        backgroundMusicPlayer: FakeBackgroundMusicPlayer(),
        soundEffectPlayer: effects,
      );
      addTearDown(audio.dispose);
      await pumpShell(tester, repository: repository, audioManager: audio);
      await _enterLanding(tester);
      await shellHandles(tester).controller.spawnRig();
      await tester.pump();
      final saves = repository.saveCount;
      final docks = shellHandles(tester).controller.state.docks;
      final rejects = effects.playedAssets
          .where((path) => path == 'audio/reject.wav')
          .length;

      final source = _dragDockSource(tester);
      await _dragBegin(tester, source);
      await _dragDropBay(tester, source, DockBayId.b4);

      // A neutral hint, no error-style rejection, and no controller call.
      expect(find.text(emptyBayDropHint), findsWidgets);
      expect(find.text('Target dock bay is empty.'), findsNothing);
      expect(
        effects.playedAssets.where((path) => path == 'audio/reject.wav'),
        hasLength(rejects),
      );
      expect(repository.saveCount, saves);
      expect(shellHandles(tester).controller.state.docks, docks);
      expect(_dragMineSite(tester).dragSource, isNull);
    });

    testWidgets('a busy drop rejects before the shared action runner', (
      tester,
    ) async {
      final repository = DelayedMiningSaveRepository();
      await repository.save(MiningSave.initial(nowUtc: _start));
      await pumpShell(tester, repository: repository);
      await _enterLanding(tester);

      final source = _dragDockSource(tester);
      await _dragBegin(tester, source);

      repository.delayNextSave = true;
      final pendingSpawn = shellHandles(tester).controller.spawnRig();
      await repository.saveStarted.future;
      final saves = repository.saveCount;

      await _dragDropCell(tester, source, _freeLandingDeployCell);
      expect(find.text('Finishing previous action…'), findsOneWidget);
      expect(repository.saveCount, saves);
      expect(
        shellHandles(
          tester,
        ).controller.state.sites[MiningSiteId.landingBasin]!.rigPlacements,
        isEmpty,
      );
      expect(_dragMineSite(tester).dragSource, isNull);

      repository.allowSave.complete();
      await pendingSpawn;
      await tester.pump(const Duration(milliseconds: 300));
    });

    testWidgets('a consumed source is silent even while another mutation is '
        'busy', (tester) async {
      final repository = DelayedMiningSaveRepository();
      await repository.save(MiningSave.initial(nowUtc: _start));
      final effects = FakeBackgroundMusicPlayer();
      final audio = AudioManager(
        backgroundMusicPlayer: FakeBackgroundMusicPlayer(),
        soundEffectPlayer: effects,
      );
      addTearDown(audio.dispose);
      await pumpShell(tester, repository: repository, audioManager: audio);
      await _enterLanding(tester);

      final source = _dragDockSource(tester);
      await _dragBegin(tester, source);
      await shellHandles(
        tester,
      ).controller.mergeDockRigs(DockBayId.b1, DockBayId.b2);
      await tester.pump(const Duration(milliseconds: 300));

      // The merge landed; a later mutation is still saving, so a live source
      // would reject busy. This one was already consumed out of band.
      repository.delayNextSave = true;
      final pendingSpawn = shellHandles(tester).controller.spawnRig();
      await repository.saveStarted.future;
      final saves = repository.saveCount;

      await _dragDropCell(tester, source, _freeLandingDeployCell);

      expect(_resultPanel, findsNothing);
      expect(
        effects.playedAssets.where((path) => path == 'audio/reject.wav'),
        isEmpty,
      );
      expect(repository.saveCount, saves);
      expect(
        shellHandles(
          tester,
        ).controller.state.sites[MiningSiteId.landingBasin]!.rigPlacements,
        isEmpty,
      );
      expect(_dragMineSite(tester).dragSource, isNull);

      repository.allowSave.complete();
      await pendingSpawn;
      await tester.pump(const Duration(milliseconds: 300));
    });

    testWidgets('a stale source is consumed without mutating', (tester) async {
      final repository = CountingMiningSaveRepository();
      await repository.save(MiningSave.initial(nowUtc: _start));
      await pumpShell(tester, repository: repository);
      await _enterLanding(tester);

      final source = _dragDockSource(tester);
      await _dragBegin(tester, source);
      await shellHandles(
        tester,
      ).controller.mergeDockRigs(DockBayId.b1, DockBayId.b2);
      await tester.pump(const Duration(milliseconds: 300));
      final saves = repository.saveCount;

      await _dragDropCell(tester, source, _freeLandingDeployCell);

      expect(repository.saveCount, saves);
      expect(
        shellHandles(
          tester,
        ).controller.state.sites[MiningSiteId.landingBasin]!.rigPlacements,
        isEmpty,
      );
      expect(_dragMineSite(tester).dragSource, isNull);
    });

    testWidgets('a refresh that invalidates the source swallows an outside '
        'release', (tester) async {
      final clock = TestClock(_start);
      final repository = CountingMiningSaveRepository();
      await repository.save(MiningSave.initial(nowUtc: _start));
      final effects = FakeBackgroundMusicPlayer();
      final audio = AudioManager(
        backgroundMusicPlayer: FakeBackgroundMusicPlayer(),
        soundEffectPlayer: effects,
      );
      addTearDown(audio.dispose);
      await pumpShell(
        tester,
        repository: repository,
        clock: clock,
        audioManager: audio,
      );
      await _enterLanding(tester);

      final gesture = await tester.startGesture(
        const Offset(180, 320),
        pointer: 75,
      );
      final source = _dragDockSource(tester, bay: DockBayId.b1, pointer: 75);
      await _dragBegin(tester, source);

      // The source bay is consumed out of band; the next tick publishes that
      // save and must not leave the stale source live.
      await shellHandles(
        tester,
      ).controller.mergeDockRigs(DockBayId.b1, DockBayId.b2);
      await pumpMiningTick(tester, clock);
      expect(
        _dragMineSite(tester).dragSource,
        isNull,
        reason: 'the refresh clears a source whose bay changed',
      );

      final saves = repository.saveCount;
      final rejects = effects.playedAssets
          .where((path) => path == 'audio/reject.wav')
          .length;
      await gesture.up();
      await tester.pump();
      _dragMineSite(tester).onDragEnd!(source);
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('Drop on a highlighted target.'), findsNothing);
      expect(
        effects.playedAssets.where((path) => path == 'audio/reject.wav'),
        hasLength(rejects),
      );
      expect(repository.saveCount, saves);
      expect(_dragMineSite(tester).dragSource, isNull);
    });

    testWidgets('navigation during a drop save leaves no hidden selection', (
      tester,
    ) async {
      final repository = DelayedMiningSaveRepository();
      await repository.save(MiningSave.initial(nowUtc: _start));
      await pumpShell(tester, repository: repository);
      await _enterLanding(tester);
      await _selectBay(tester, DockBayId.b1);

      final source = _dragDockSource(tester);
      await _dragBegin(tester, source);
      final oldScreen = _dragMineSite(tester);
      repository.delayNextSave = true;
      oldScreen.onGridDrop!(source, _freeLandingDeployCell);
      await repository.saveStarted.future;

      await tester.tap(find.byKey(const Key('mine-site-back')));
      await tester.pump();
      repository.allowSave.complete();
      await tester.binding.idle();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.byKey(const Key('site-deck-scroll')), findsOneWidget);
      final state = shellHandles(tester).controller.state;
      expect(state.docks[MiningPlanetId.homeworld]![DockBayId.b1], isNull);
      expect(state.sites[MiningSiteId.landingBasin]!.rigPlacements, [
        MiningRigPlacement(tier: RigTier.t1, cell: _freeLandingDeployCell),
      ]);

      // A late callback from the screen that owned the drag is ignored.
      oldScreen.onGridDrop!(source, _freeLandingDeployCell);
      await tester.pump(const Duration(milliseconds: 300));
      expect(
        shellHandles(
          tester,
        ).controller.state.sites[MiningSiteId.landingBasin]!.rigPlacements,
        hasLength(1),
      );
    });

    testWidgets('a failed drop save rejects and keeps the pre-drag selection', (
      tester,
    ) async {
      final repository = FailingMiningSaveRepository();
      await repository.save(MiningSave.initial(nowUtc: _start));
      final effects = FakeBackgroundMusicPlayer();
      final audio = AudioManager(
        backgroundMusicPlayer: FakeBackgroundMusicPlayer(),
        soundEffectPlayer: effects,
      );
      addTearDown(audio.dispose);
      await pumpShell(tester, repository: repository, audioManager: audio);
      await _enterLanding(tester);
      await _selectBay(tester, DockBayId.b2);

      final source = _dragDockSource(tester);
      await _dragBegin(tester, source);
      repository.failSaves = true;
      await _dragDropCell(tester, source, _freeLandingDeployCell);

      final state = shellHandles(tester).controller.state;
      expect(state.sites[MiningSiteId.landingBasin]!.rigPlacements, isEmpty);
      expect(state.docks[MiningPlanetId.homeworld]![DockBayId.b1], RigTier.t1);
      expect(find.text('Action failed.'), findsOneWidget);
      expect(
        effects.playedAssets.where((path) => path == 'audio/reject.wav'),
        hasLength(1),
      );
      expect(_dragMineSite(tester).dragSource, isNull);
      expect(_dragMineSite(tester).fleetDock.selectedBayId, DockBayId.b2);
    });

    testWidgets('a failed merge drop keeps the pre-drag selection', (
      tester,
    ) async {
      final repository = FailingMiningSaveRepository();
      await repository.save(MiningSave.initial(nowUtc: _start));
      await pumpShell(tester, repository: repository);
      await _enterLanding(tester);
      await _selectBay(tester, DockBayId.b1);

      repository.failSaves = true;
      final failed = _dragDockSource(tester, bay: DockBayId.b2);
      await _dragBegin(tester, failed);
      await _dragDropBay(tester, failed, DockBayId.b1);

      var state = shellHandles(tester).controller.state;
      expect(state.docks[MiningPlanetId.homeworld]![DockBayId.b1], RigTier.t1);
      expect(state.docks[MiningPlanetId.homeworld]![DockBayId.b2], RigTier.t1);
      expect(_dragMineSite(tester).fleetDock.selectedBayId, DockBayId.b1);

      repository.failSaves = false;
      final merged = _dragDockSource(tester, bay: DockBayId.b1);
      await _dragBegin(tester, merged);
      await _dragDropBay(tester, merged, DockBayId.b2);

      state = shellHandles(tester).controller.state;
      expect(state.docks[MiningPlanetId.homeworld]![DockBayId.b1], isNull);
      expect(state.docks[MiningPlanetId.homeworld]![DockBayId.b2], RigTier.t2);
      expect(_dragMineSite(tester).fleetDock.selectedBayId, DockBayId.b2);
    });

    testWidgets('a second real drag cannot claim, hover, or clear the owner', (
      tester,
    ) async {
      final repository = CountingMiningSaveRepository();
      await repository.save(MiningSave.initial(nowUtc: _start));
      await pumpShell(tester, repository: repository);
      await _enterLanding(tester);
      await _selectBay(tester, DockBayId.b1);
      final target = await _revealGridCell(tester, _freeLandingDeployCell);
      final saves = repository.saveCount;
      final bay1 = tester.getCenter(find.byKey(const ValueKey<String>('b1')));
      final bay2 = tester.getCenter(find.byKey(const ValueKey<String>('b2')));
      final bay3 = tester.getCenter(find.byKey(const ValueKey<String>('b3')));

      // Two real sources claim in the same frame, before the shell can rebuild
      // the second bay as disabled. Only the first becomes the owner.
      final owner = await tester.startGesture(bay1, pointer: 71);
      await owner.moveBy(const Offset(0, -24));
      final rival = await tester.startGesture(bay2, pointer: 72);
      await rival.moveBy(const Offset(0, -24));
      expect(repository.saveCount, saves);
      await tester.pump();

      final source = _dragMineSite(tester).dragSource;
      expect(source, isNotNull);
      expect(source!.pointer, 71);
      expect(source.bayId, DockBayId.b1);

      final screen = tester.state<MineSiteScreenState>(
        find.byType(MineSiteScreen),
      );
      await owner.moveTo(target);
      await tester.pump();
      expect(screen.hoveredCell, _freeLandingDeployCell);

      // The rejected source's raw move and leave must not erase the owner's
      // hover or mutate anything.
      await rival.moveTo(target);
      await tester.pump();
      expect(
        screen.hoveredCell,
        _freeLandingDeployCell,
        reason: 'a non-owner move must not clear the owner hover',
      );
      await rival.moveTo(bay3);
      await tester.pump();
      expect(
        screen.hoveredCell,
        _freeLandingDeployCell,
        reason: 'a non-owner leave must not clear the owner hover',
      );
      await rival.up();
      await tester.pump();
      expect(_dragMineSite(tester).dragSource, same(source));
      expect(repository.saveCount, saves);
      expect(
        shellHandles(
          tester,
        ).controller.state.docks[MiningPlanetId.homeworld]![DockBayId.b3],
        isNull,
      );

      // The owner still commits exactly once.
      await owner.moveTo(target);
      await owner.up();
      await tester.pump(const Duration(milliseconds: 300));
      expect(repository.saveCount, saves + 1);
      expect(
        shellHandles(
          tester,
        ).controller.state.sites[MiningSiteId.landingBasin]!.rigPlacements,
        [MiningRigPlacement(tier: RigTier.t1, cell: _freeLandingDeployCell)],
      );
    });

    testWidgets('completion alone cannot reject; a genuine outside release '
        'rejects once', (tester) async {
      final repository = CountingMiningSaveRepository();
      await repository.save(MiningSave.initial(nowUtc: _start));
      final effects = FakeBackgroundMusicPlayer();
      final audio = AudioManager(
        backgroundMusicPlayer: FakeBackgroundMusicPlayer(),
        soundEffectPlayer: effects,
      );
      addTearDown(audio.dispose);
      await pumpShell(tester, repository: repository, audioManager: audio);
      await _enterLanding(tester);
      await _selectBay(tester, DockBayId.b1);

      final gesture = await tester.startGesture(
        const Offset(180, 320),
        pointer: 73,
      );
      final source = _dragDockSource(tester, bay: DockBayId.b2, pointer: 73);
      await _dragBegin(tester, source);

      // A framework completion before the shell Listener records the release
      // must wait for the matching pointer-up rather than reject or clear.
      _dragMineSite(tester).onDragEnd!(source);
      await gesture.up();
      await tester.pump();

      expect(_dragMineSite(tester).dragSource, isNull);
      expect(find.text('Drop on a highlighted target.'), findsOneWidget);
      expect(
        effects.playedAssets.where((path) => path == 'audio/reject.wav'),
        hasLength(1),
      );
      expect(_dragMineSite(tester).fleetDock.selectedBayId, DockBayId.b1);

      _dragMineSite(tester).onDragEnd!(source);
      await tester.pump();
      expect(
        effects.playedAssets.where((path) => path == 'audio/reject.wav'),
        hasLength(1),
        reason: 'a late completion must not dispatch or reject again',
      );
    });

    testWidgets('a system cancellation clears silently and blocks late '
        'callbacks', (tester) async {
      final repository = CountingMiningSaveRepository();
      await repository.save(MiningSave.initial(nowUtc: _start));
      final effects = FakeBackgroundMusicPlayer();
      final audio = AudioManager(
        backgroundMusicPlayer: FakeBackgroundMusicPlayer(),
        soundEffectPlayer: effects,
      );
      addTearDown(audio.dispose);
      await pumpShell(tester, repository: repository, audioManager: audio);
      await _enterLanding(tester);
      await _selectBay(tester, DockBayId.b1);

      final gesture = await tester.startGesture(
        const Offset(180, 320),
        pointer: 74,
      );
      final source = _dragDockSource(tester, bay: DockBayId.b2, pointer: 74);
      await _dragBegin(tester, source);
      final screen = _dragMineSite(tester);

      await gesture.cancel();
      await tester.pump();
      expect(_dragMineSite(tester).dragSource, isNull);
      expect(
        effects.playedAssets.where((path) => path == 'audio/reject.wav'),
        isEmpty,
      );
      expect(_dragMineSite(tester).fleetDock.selectedBayId, DockBayId.b1);

      screen.onGridDrop!(source, _freeLandingDeployCell);
      screen.onDragEnd!(source);
      await tester.pump(const Duration(milliseconds: 300));
      expect(
        shellHandles(
          tester,
        ).controller.state.sites[MiningSiteId.landingBasin]!.rigPlacements,
        isEmpty,
      );
      expect(
        effects.playedAssets.where((path) => path == 'audio/reject.wav'),
        isEmpty,
      );
    });

    testWidgets('tap, spawn, build, and sell cannot mutate during a drag', (
      tester,
    ) async {
      final repository = CountingMiningSaveRepository();
      await repository.save(deployedLandingState(_start, cargo: 50));
      await pumpShell(tester, repository: repository);
      await _enterLanding(tester);
      await _selectBay(tester, DockBayId.b2);

      final source = _dragDockSource(tester, bay: DockBayId.b2);
      await _dragBegin(tester, source);

      await tapGridCell(tester, _freeLandingDeployCell);
      expect(_dragMineSite(tester).dragSource, same(source));
      expect(
        shellHandles(
          tester,
        ).controller.state.sites[MiningSiteId.landingBasin]!.rigPlacements,
        hasLength(1),
      );

      await tester.tap(find.byKey(const Key('fleet-dock-spawn')));
      await tester.pump();
      var state = shellHandles(tester).controller.state;
      expect(state.cash, 100);
      expect(state.docks[MiningPlanetId.homeworld]![DockBayId.b1], isNull);
      expect(_dragMineSite(tester).dragSource, same(source));

      await tester.tap(find.byKey(const Key('fleet-dock-build')));
      await tester.pump();
      state = shellHandles(tester).controller.state;
      expect(state.cash, 100);
      expect(state.docks[MiningPlanetId.homeworld]![DockBayId.b1], isNull);
      expect(_dragMineSite(tester).dragSource, same(source));

      await tester.tap(find.byKey(const Key('mine-site-sell')));
      await tester.pump();
      state = shellHandles(tester).controller.state;
      expect(state.sites[MiningSiteId.landingBasin]!.storedAmount, 50);
      expect(_dragMineSite(tester).dragSource, same(source));

      _dragMineSite(tester).onDragEnd!(source);
      await tester.pump();
      expect(_dragMineSite(tester).dragSource, isNull);
      expect(_dragMineSite(tester).fleetDock.selectedBayId, DockBayId.b2);
    });

    testWidgets('a real drag survives a refresh tick and rederives exact-cargo '
        'legality without a second dispatch', (tester) async {
      final clock = TestClock(_start);
      final repository = CountingMiningSaveRepository();
      await repository.save(_dragCargoState(_landingSeamCell));
      await pumpShell(
        tester,
        repository: repository,
        clock: clock,
        viewport: const Size(390, 844),
      );
      await _enterLanding(tester);

      final moves = _dragMineSite(
        tester,
      ).view.movableCellsByRig[_landingSeamCell]!;
      // A pocket destination has a quarter-weight capacity (900), so the
      // 899.75 cargo fits now and 900.25 does not after the tick. Keep it clear
      // of the right-hand depth rail.
      final pocketMoves = moves.where((cell) => cell.y >= 19 && cell.x <= 5);
      expect(pocketMoves, isNotEmpty);
      final target = pocketMoves.reduce((candidate, other) {
        int distance(MiningGridCell cell) =>
            (cell.x - _landingSeamCell.x).abs() +
            (cell.y - _landingSeamCell.y).abs();
        return distance(candidate) <= distance(other) ? candidate : other;
      });
      final top = target.y <= _landingSeamCell.y ? target : _landingSeamCell;
      final bottom = target.y <= _landingSeamCell.y ? _landingSeamCell : target;
      await _revealGridPair(tester, top, bottom);
      // Snap an out-of-range reveal back into the extent before the tick, so
      // the refresh cannot clamp the scroll and invalidate the hover.
      final scroll = _mapScrollPosition(tester);
      scroll.jumpTo(
        scroll.pixels.clamp(scroll.minScrollExtent, scroll.maxScrollExtent),
      );
      await tester.pump();
      final saves = repository.saveCount;

      final gesture = await tester.startGesture(
        _gridCellPoint(tester, _landingSeamCell),
        pointer: 105,
      );
      await tester.pump(const Duration(milliseconds: 600));
      final source = _dragMineSite(tester).dragSource!;
      final wrapperKey = Key(
        'mining-rig-drag-${_landingSeamCell.x}-${_landingSeamCell.y}',
      );
      final wrapper = tester.element(find.byKey(wrapperKey));
      final ghost = tester.element(
        find.byKey(const Key('mining-rig-drag-ghost')),
      );

      // Hold one raw hover across the tick; the blocked copy must come from the
      // freshly published view, not a snapshot taken at hover time.
      await gesture.moveTo(_gridCellPoint(tester, target));
      await tester.pump();
      var hover = tester.state<MineSiteScreenState>(
        find.byType(MineSiteScreen),
      );
      expect(hover.hoveredCell, target);
      expect(
        hover.dragHoverHint,
        isNull,
        reason: 'the hovered move is legal before the cargo tick',
      );

      await pumpMiningTick(tester, clock, elapsed: const Duration(seconds: 2));
      expect(_dragMineSite(tester).dragSource, same(source));
      expect(_dragMineSite(tester).view.movingFrom, _landingSeamCell);
      expect(
        tester.element(find.byKey(wrapperKey)),
        same(wrapper),
        reason: 'the long-press wrapper survives the tick',
      );
      expect(
        tester.element(find.byKey(const Key('mining-rig-drag-ghost'))),
        same(ghost),
        reason: 'the live avatar is not rebuilt by the refresh',
      );
      expect(
        _dragMineSite(tester).view.movableCellsByRig[_landingSeamCell]!,
        isNot(contains(target)),
      );
      hover = tester.state<MineSiteScreenState>(find.byType(MineSiteScreen));
      expect(
        hover.hoveredCell,
        target,
        reason: 'the raw hover geometry survives the refresh',
      );
      expect(hover.dragHoverHint, 'Sell cargo before moving this rig.');

      await gesture.up();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Sell cargo before moving this rig.'), findsOneWidget);
      expect(repository.saveCount, saves);
      expect(_dragMineSite(tester).dragSource, isNull);
      hover = tester.state<MineSiteScreenState>(find.byType(MineSiteScreen));
      expect(hover.hoveredCell, isNull);
      expect(hover.dragHoverHint, isNull);

      // The consumed session cannot dispatch again on a late callback.
      _dragMineSite(tester).onGridDrop!(source, target);
      await tester.pump(const Duration(milliseconds: 300));
      expect(repository.saveCount, saves);
      expect(find.text('Sell cargo before moving this rig.'), findsOneWidget);
    });

    testWidgets('popping the shell mid-drag hides the ghost, blocks post-pop '
        'drops, and disposes cleanly', (tester) async {
      final clock = TestClock(_start);
      final repository = CountingMiningSaveRepository();
      await repository.save(MiningSave.initial(nowUtc: _start));
      final audio = RecordingAudioManager();
      addTearDown(audio.dispose);
      final alerts = StorageAlerts(platform: FakeStorageAlertPlatform());
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              key: const Key('test-menu'),
              body: Center(
                child: TextButton(
                  key: const Key('open-shell'),
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => MiningShell(
                        repository: repository,
                        nowUtc: clock.call,
                        audioManager: audio,
                        storageAlerts: alerts,
                        initialHomeView: MiningHomeView.sites,
                      ),
                    ),
                  ),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.byKey(const Key('open-shell')));
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      await tester.pump();
      await _enterLanding(tester);
      final target = await _revealGridCell(tester, _freeLandingDeployCell);
      final saves = repository.saveCount;

      final gesture = await tester.startGesture(
        tester.getCenter(find.byKey(const ValueKey<String>('b1'))),
        pointer: 171,
      );
      await tester.pump();
      await gesture.moveBy(const Offset(0, -24));
      await tester.pump();
      final source = _dragMineSite(tester).dragSource!;
      expect(find.byKey(const Key('mining-rig-drag-ghost')), findsOneWidget);

      // Popping the route cancels the drag immediately so the ghost disappears
      // and a release on the outgoing grid target cannot mutate or save.
      tester.state<NavigatorState>(find.byType(Navigator)).pop();
      await tester.pump();
      expect(find.byKey(const Key('mining-rig-drag-ghost')), findsNothing);
      expect(_dragMineSite(tester).dragSource, isNull);

      await gesture.moveTo(target);
      await gesture.up();
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.byKey(const Key('test-menu')), findsOneWidget);
      expect(find.byType(MiningShell), findsNothing);
      expect(find.byKey(const Key('mining-rig-drag-ghost')), findsNothing);
      // Only dispose's lifecycle checkpoint runs; the post-pop drop did not
      // deploy or save.
      expect(repository.saveCount, saves + 1);
      expect(audio.count(GameSound.reject), 0);

      final saved = await repository.load(nowUtc: _start);
      expect(
        saved.state.sites[MiningSiteId.landingBasin]!.rigPlacements,
        isEmpty,
      );
      expect(source.bayId, DockBayId.b1);
    });

    testWidgets('a cancelled dock drag cannot move a new dock drag label and '
        'early long-press moves keep the label aligned', (tester) async {
      final repository = CountingMiningSaveRepository();
      await repository.save(deployedLandingState(_start));
      await pumpShell(
        tester,
        repository: repository,
        viewport: const Size(874, 402),
      );
      await _enterLanding(tester);

      // Cancelled dock drag whose finger stays down and keeps moving.
      final stale = await tester.startGesture(
        tester.getCenter(find.byKey(const ValueKey<String>('b2'))),
        pointer: 181,
      );
      await tester.pump();
      await stale.moveBy(const Offset(-24, 0));
      await tester.pump();
      expect(_dragMineSite(tester).dragSource, isNotNull);

      shellHandles(tester).openSettings();
      await tester.pump(const Duration(milliseconds: 400));
      Navigator.of(
        tester.element(find.byKey(const Key('mining-settings-sheet'))),
      ).pop();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 400));
      expect(_dragMineSite(tester).dragSource, isNull);

      // Start a new dock drag on b2 and move the stale finger around.
      final active = await tester.startGesture(
        tester.getCenter(find.byKey(const ValueKey<String>('b2'))),
        pointer: 182,
      );
      await tester.pump();
      await active.moveTo(const Offset(868, 6));
      await tester.pump();
      await tester.pump();
      final label = find.text('RELEASE TO PLACE, UPGRADE, OR MERGE');
      expect(label, findsOneWidget);
      final beforeStale = tester.getRect(label);

      await stale.moveTo(const Offset(200, 200));
      await tester.pump();
      expect(tester.getRect(label), beforeStale);

      await stale.cancel();
      await active.cancel();
      await tester.pump();
      expect(_dragMineSite(tester).dragSource, isNull);

      // Placed long-press drag: first move delta before the shell repaints
      // must still advance the ghost label position.
      final cellPoint = await _revealGridCell(tester, landingRigCell);
      final placed = await tester.startGesture(cellPoint, pointer: 183);
      await tester.binding.delayed(const Duration(milliseconds: 600));
      // Move before any pump so widget.dragSource is still null on the first
      // onDragUpdate.
      await placed.moveBy(const Offset(120, -40));
      await tester.pump();
      await tester.pump();
      final placedLabel = tester.getRect(
        find.descendant(
          of: find.byKey(const Key('mining-rig-drag-ghost')),
          matching: find.byType(Container),
        ),
      );
      final expectedLeft = ((cellPoint.dx + 120) - placedLabel.width / 2).clamp(
        8.0,
        874 - placedLabel.width - 8,
      );
      expect(placedLabel.left, closeTo(expectedLeft, 2));

      await placed.cancel();
      await tester.pump();
    });

    testWidgets('bay hover copy comes from the live view and captured tier', (
      tester,
    ) async {
      final repository = CountingMiningSaveRepository();
      await repository.save(_dragTierState());
      await pumpShell(tester, repository: repository);
      await _enterLanding(tester);

      final source = _dragDockSource(tester, bay: DockBayId.b1);
      await _dragBegin(tester, source);
      var hover = tester.state<MineSiteScreenState>(
        find.byType(MineSiteScreen),
      );

      hover.hoverBay(DockBayId.b1);
      expect(hover.dragHoverHint, 'Choose two different dock bays.');
      hover.hoverBay(DockBayId.b3);
      expect(hover.dragHoverHint, emptyBayDropHint);
      hover.hoverBay(DockBayId.b2);
      expect(
        hover.dragHoverHint,
        'Rigs must be the same tier.',
        reason: 'the target rig rejects the captured source tier',
      );

      hover.hoverCell(landingRigCell);
      expect(hover.hoveredBayId, isNull);
      expect(
        hover.dragHoverHint,
        isNull,
        reason: 'the same-tier placed rig is a legal upgrade target',
      );

      hover.clearDragHover();
      expect(hover.hoveredCell, isNull);
      expect(hover.dragHoverHint, isNull);

      _dragMineSite(tester).onDragEnd!(source);
      await tester.pump();
      hover = tester.state<MineSiteScreenState>(find.byType(MineSiteScreen));
      expect(hover.hoveredCell, isNull);
      expect(hover.dragHoverHint, isNull);
    });
  });

  group('merge and upgrade rewards', () {
    Finder reward() => find.byKey(const Key('mining-merge-reward'));

    Future<void> settleReward(WidgetTester tester, [int ms = 100]) async {
      await tester.binding.idle();
      await tester.pump(Duration(milliseconds: ms));
    }

    Future<void> mergeTap(
      WidgetTester tester,
      DockBayId from,
      DockBayId to,
    ) async {
      await _selectBay(tester, from);
      await tester.tap(find.byKey(ValueKey<String>(to.name)));
      await settleReward(tester);
    }

    testWidgets('a tap merge rewards its target bay once after the save', (
      tester,
    ) async {
      final repository = CountingMiningSaveRepository();
      await repository.save(MiningSave.initial(nowUtc: _start));
      final audio = RecordingAudioManager();
      addTearDown(audio.dispose);
      await pumpShell(tester, repository: repository, audioManager: audio);
      await _enterLanding(tester);
      final saves = repository.saveCount;

      await mergeTap(tester, DockBayId.b1, DockBayId.b2);

      final shown = _dragMineSite(tester).mergeReward!;
      expect(shown.bayId, DockBayId.b2);
      expect(shown.cell, isNull);
      expect(shown.tier, RigTier.t2);
      expect(reward(), findsOneWidget);
      expect(find.text('T2!'), findsOneWidget);
      expect(audio.count(GameSound.merge), 1);
      expect(repository.saveCount, saves + 1);
      expect(_dragMineSite(tester).fleetDock.selectedBayId, DockBayId.b2);

      await tester.pump(const Duration(milliseconds: 400));
      expect(reward(), findsNothing);
      expect(_dragMineSite(tester).mergeReward, isNull);
    });

    testWidgets('a dock drag merge rewards its target bay once', (
      tester,
    ) async {
      final repository = CountingMiningSaveRepository();
      await repository.save(MiningSave.initial(nowUtc: _start));
      final audio = RecordingAudioManager();
      addTearDown(audio.dispose);
      await pumpShell(tester, repository: repository, audioManager: audio);
      await _enterLanding(tester);

      final source = _dragDockSource(tester);
      await _dragBegin(tester, source);
      await _dragDropBay(tester, source, DockBayId.b2);

      final shown = _dragMineSite(tester).mergeReward!;
      expect(shown.bayId, DockBayId.b2);
      expect(shown.cell, isNull);
      expect(shown.tier, RigTier.t2);
      expect(reward(), findsOneWidget);
      expect(find.text('T2!'), findsOneWidget);
      expect(audio.count(GameSound.merge), 1);
      expect(_dragMineSite(tester).fleetDock.selectedBayId, DockBayId.b2);
    });

    testWidgets('a tap upgrade rewards the placed cell with its new tier', (
      tester,
    ) async {
      final repository = CountingMiningSaveRepository();
      await repository.save(_dragTierState());
      final audio = RecordingAudioManager();
      addTearDown(audio.dispose);
      await pumpShell(tester, repository: repository, audioManager: audio);
      await _enterLanding(tester);
      await _selectBay(tester, DockBayId.b1);

      await tapGridCell(tester, landingRigCell);
      await settleReward(tester);

      final shown = _dragMineSite(tester).mergeReward!;
      expect(shown.bayId, isNull);
      expect(shown.cell, landingRigCell);
      expect(shown.tier, RigTier.t3);
      expect(reward(), findsOneWidget);
      expect(find.text('T3!'), findsOneWidget);
      expect(audio.count(GameSound.merge), 1);
      expect(
        shellHandles(tester)
            .controller
            .state
            .sites[MiningSiteId.landingBasin]!
            .rigPlacements
            .single,
        MiningRigPlacement(tier: RigTier.t3, cell: landingRigCell),
      );
      expect(_dragMineSite(tester).fleetDock.selectedBayId, isNull);
    });

    testWidgets('a dock drag upgrade rewards the placed cell', (tester) async {
      final base = deployedLandingState(_start);
      final repository = CountingMiningSaveRepository();
      await repository.save(
        base.copyWith(
          docks: {
            ...base.docks,
            MiningPlanetId.homeworld: {
              ...base.docks[MiningPlanetId.homeworld]!,
              DockBayId.b1: RigTier.t1,
            },
          },
        ),
      );
      final audio = RecordingAudioManager();
      addTearDown(audio.dispose);
      await pumpShell(tester, repository: repository, audioManager: audio);
      await _enterLanding(tester);

      final source = _dragDockSource(tester);
      await _dragBegin(tester, source);
      await _dragDropCell(tester, source, landingRigCell);

      final shown = _dragMineSite(tester).mergeReward!;
      expect(shown.bayId, isNull);
      expect(shown.cell, landingRigCell);
      expect(shown.tier, RigTier.t2);
      expect(reward(), findsOneWidget);
      expect(find.text('T2!'), findsOneWidget);
      expect(audio.count(GameSound.merge), 1);
    });

    testWidgets('no reward or merge cue exists while the save is in flight', (
      tester,
    ) async {
      final repository = DelayedMiningSaveRepository();
      final base = deployedLandingState(_start);
      await repository.save(
        base.copyWith(
          docks: {
            ...base.docks,
            MiningPlanetId.homeworld: {
              ...base.docks[MiningPlanetId.homeworld]!,
              DockBayId.b1: RigTier.t1,
            },
          },
          sites: {
            ...base.sites,
            MiningSiteId.landingBasin: base.sites[MiningSiteId.landingBasin]!
                .copyWith(
                  rigPlacements: const [
                    MiningRigPlacement(
                      tier: RigTier.t1,
                      cell: MiningGridCell(0, 19),
                    ),
                    MiningRigPlacement(
                      tier: RigTier.t1,
                      cell: MiningGridCell(2, 19),
                    ),
                  ],
                ),
          },
        ),
      );
      final audio = RecordingAudioManager();
      addTearDown(audio.dispose);
      await pumpShell(tester, repository: repository, audioManager: audio);
      await _enterLanding(tester);
      await _selectBay(tester, DockBayId.b1);

      repository.delayNextSave = true;
      await tester.tap(find.byKey(const ValueKey<String>('b2')));
      await repository.saveStarted.future;
      await tester.pump();

      expect(_dragMineSite(tester).mergeReward, isNull);
      expect(reward(), findsNothing);
      expect(audio.count(GameSound.merge), 0);
      expect(_dragMineSite(tester).fleetDock.selectedBayId, DockBayId.b1);

      repository.allowSave.complete();
      await settleReward(tester);
      expect(_dragMineSite(tester).mergeReward!.bayId, DockBayId.b2);
      expect(audio.count(GameSound.merge), 1);
      expect(_dragMineSite(tester).fleetDock.selectedBayId, DockBayId.b2);

      // Let the bay reward expire, then release a placed merge onto its
      // same-tier target and hold its save pending on the same site.
      await tester.pump(const Duration(milliseconds: 400));
      expect(_dragMineSite(tester).mergeReward, isNull);
      expect(reward(), findsNothing);

      repository
        ..saveStarted = Completer<void>()
        ..allowSave = Completer<void>();
      const mergeFrom = MiningGridCell(0, 19);
      const mergeTo = MiningGridCell(2, 19);
      repository.delayNextSave = true;
      final source = _dragPlacedSource(tester, mergeFrom);
      await _dragBegin(tester, source);
      _dragMineSite(tester).onGridDrop!(source, mergeTo);
      await repository.saveStarted.future;
      await tester.pump();

      expect(_dragMineSite(tester).mergeReward, isNull);
      expect(reward(), findsNothing);
      expect(audio.count(GameSound.merge), 1);

      repository.allowSave.complete();
      await settleReward(tester);
      final placed = _dragMineSite(tester).mergeReward!;
      expect(placed.bayId, isNull);
      expect(placed.cell, mergeTo);
      expect(placed.tier, RigTier.t2);
      expect(reward(), findsOneWidget);
      expect(find.text('T2!'), findsOneWidget);
      expect(audio.count(GameSound.merge), 2);
      expect(
        shellHandles(
          tester,
        ).controller.state.sites[MiningSiteId.landingBasin]!.rigPlacements,
        const [
          MiningRigPlacement(tier: RigTier.t2, cell: MiningGridCell(2, 19)),
        ],
      );
    });

    testWidgets('a rejected save leaves no reward and keeps the source bay', (
      tester,
    ) async {
      final repository = FailingMiningSaveRepository();
      await repository.save(MiningSave.initial(nowUtc: _start));
      final audio = RecordingAudioManager();
      addTearDown(audio.dispose);
      await pumpShell(tester, repository: repository, audioManager: audio);
      await _enterLanding(tester);

      repository.failSaves = true;
      await mergeTap(tester, DockBayId.b1, DockBayId.b2);

      expect(find.text('Action failed.'), findsOneWidget);
      expect(_dragMineSite(tester).mergeReward, isNull);
      expect(reward(), findsNothing);
      expect(audio.count(GameSound.merge), 0);
      expect(audio.count(GameSound.reject), 1);
      expect(_dragMineSite(tester).fleetDock.selectedBayId, DockBayId.b1);
    });

    testWidgets('a late success on another surface creates no reward or cue', (
      tester,
    ) async {
      final base = deployedLandingState(_start);
      final repository = DelayedMiningSaveRepository();
      await repository.save(
        base.copyWith(
          docks: {
            ...base.docks,
            MiningPlanetId.homeworld: {
              ...base.docks[MiningPlanetId.homeworld]!,
              DockBayId.b1: RigTier.t1,
            },
          },
          sites: {
            ...base.sites,
            MiningSiteId.landingBasin: base.sites[MiningSiteId.landingBasin]!
                .copyWith(
                  rigPlacements: const [
                    MiningRigPlacement(
                      tier: RigTier.t2,
                      cell: MiningGridCell(0, 19),
                    ),
                    MiningRigPlacement(
                      tier: RigTier.t2,
                      cell: MiningGridCell(2, 19),
                    ),
                  ],
                ),
          },
        ),
      );
      final audio = RecordingAudioManager();
      addTearDown(audio.dispose);
      await pumpShell(tester, repository: repository, audioManager: audio);
      await _enterLanding(tester);
      await _selectBay(tester, DockBayId.b1);

      repository.delayNextSave = true;
      final source = _dragDockSource(tester);
      await _dragBegin(tester, source);
      _dragMineSite(tester).onBayDrop!(source, DockBayId.b2);
      await repository.saveStarted.future;

      await tester.tap(find.byKey(const Key('mine-site-back')));
      await tester.pump();
      expect(find.byKey(const Key('site-deck-scroll')), findsOneWidget);

      repository.allowSave.complete();
      await tester.binding.idle();
      await tester.pump(const Duration(milliseconds: 500));

      expect(find.byKey(const Key('site-deck-scroll')), findsOneWidget);
      expect(reward(), findsNothing);
      expect(
        audio.count(GameSound.merge),
        0,
        reason: 'a late merge on a gone surface stays silent',
      );
      expect(
        shellHandles(
          tester,
        ).controller.state.sites[MiningSiteId.landingBasin]!.rigPlacements,
        const [
          MiningRigPlacement(tier: RigTier.t2, cell: MiningGridCell(0, 19)),
          MiningRigPlacement(tier: RigTier.t2, cell: MiningGridCell(2, 19)),
        ],
      );
      // Re-entering cannot replay the consumed reward.
      await _enterLanding(tester);
      expect(reward(), findsNothing);

      // A placed-rig merge resolving after leaving the site also stays silent.
      repository
        ..saveStarted = Completer<void>()
        ..allowSave = Completer<void>();
      const mergeFrom = MiningGridCell(0, 19);
      const mergeTo = MiningGridCell(2, 19);
      repository.delayNextSave = true;
      final placedSource = _dragPlacedSource(tester, mergeFrom);
      await _dragBegin(tester, placedSource);
      _dragMineSite(tester).onGridDrop!(placedSource, mergeTo);
      await repository.saveStarted.future;

      await tester.tap(find.byKey(const Key('mine-site-back')));
      await tester.pump();
      expect(find.byKey(const Key('site-deck-scroll')), findsOneWidget);

      repository.allowSave.complete();
      await tester.binding.idle();
      await tester.pump(const Duration(milliseconds: 500));

      expect(find.byKey(const Key('site-deck-scroll')), findsOneWidget);
      expect(reward(), findsNothing);
      expect(
        audio.count(GameSound.merge),
        0,
        reason: 'a late placed merge on a gone surface stays silent',
      );
      expect(
        shellHandles(
          tester,
        ).controller.state.sites[MiningSiteId.landingBasin]!.rigPlacements,
        const [
          MiningRigPlacement(tier: RigTier.t3, cell: MiningGridCell(2, 19)),
        ],
      );
      await _enterLanding(tester);
      expect(reward(), findsNothing);
    });

    testWidgets('a merge resolving after the shell is popped stays silent', (
      tester,
    ) async {
      final clock = TestClock(_start);
      final repository = DelayedMiningSaveRepository();
      await repository.save(MiningSave.initial(nowUtc: _start));
      final audio = RecordingAudioManager();
      addTearDown(audio.dispose);
      final alerts = StorageAlerts(platform: FakeStorageAlertPlatform());
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              key: const Key('test-menu'),
              body: Center(
                child: TextButton(
                  key: const Key('open-shell'),
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => MiningShell(
                        repository: repository,
                        nowUtc: clock.call,
                        audioManager: audio,
                        storageAlerts: alerts,
                        initialHomeView: MiningHomeView.sites,
                      ),
                    ),
                  ),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.byKey(const Key('open-shell')));
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      await tester.pump();
      await _enterLanding(tester);
      await _selectBay(tester, DockBayId.b1);

      repository.delayNextSave = true;
      await tester.tap(find.byKey(const ValueKey<String>('b2')));
      await repository.saveStarted.future;

      tester.state<NavigatorState>(find.byType(Navigator)).pop();
      await tester.pump(const Duration(milliseconds: 100));
      expect(
        find.byType(MiningShell),
        findsOneWidget,
        reason: 'the outgoing shell is still mounted during its exit frame',
      );

      repository.allowSave.complete();
      await tester.pump();
      await tester.pump();

      expect(reward(), findsNothing);
      expect(_dragMineSite(tester).mergeReward, isNull);
      expect(find.text('T2!'), findsNothing);
      expect(
        audio.count(GameSound.merge),
        0,
        reason: 'a merge resolving on the popped shell stays silent',
      );
      expect(
        _dragMineSite(tester).fleetDock.selectedBayId,
        isNull,
        reason: 'the popped shell cannot select a reward target',
      );

      await tester.pumpAndSettle();
      expect(find.byKey(const Key('test-menu')), findsOneWidget);
      expect(find.byType(MiningShell), findsNothing);
      expect(reward(), findsNothing);
    });

    testWidgets('opening Settings clears the live reward', (tester) async {
      final repository = CountingMiningSaveRepository();
      await repository.save(MiningSave.initial(nowUtc: _start));
      await pumpShell(tester, repository: repository);
      await _enterLanding(tester);

      await mergeTap(tester, DockBayId.b1, DockBayId.b2);
      expect(reward(), findsOneWidget);

      shellHandles(tester).openSettings();
      await tester.pump();
      expect(find.byKey(const Key('mining-settings-sheet')), findsOneWidget);
      expect(reward(), findsNothing);
      expect(_dragMineSite(tester).mergeReward, isNull);
    });

    testWidgets('opening Technology clears the live reward', (tester) async {
      final repository = CountingMiningSaveRepository();
      await repository.save(MiningSave.initial(nowUtc: _start));
      await pumpShell(tester, repository: repository);
      await _enterLanding(tester);

      await mergeTap(tester, DockBayId.b1, DockBayId.b2);
      expect(reward(), findsOneWidget);

      shellHandles(tester).openTechnology();
      await tester.pump();
      expect(find.byKey(const Key('mining-technology-sheet')), findsOneWidget);
      expect(reward(), findsNothing);
      expect(_dragMineSite(tester).mergeReward, isNull);
    });

    testWidgets('a merge resolving under Settings creates no reward or cue', (
      tester,
    ) async {
      final repository = DelayedMiningSaveRepository();
      await repository.save(MiningSave.initial(nowUtc: _start));
      final audio = RecordingAudioManager();
      addTearDown(audio.dispose);
      await pumpShell(tester, repository: repository, audioManager: audio);
      await _enterLanding(tester);
      await _selectBay(tester, DockBayId.b1);

      repository.delayNextSave = true;
      await tester.tap(find.byKey(const ValueKey<String>('b2')));
      await repository.saveStarted.future;
      await tester.pump();

      shellHandles(tester).openSettings();
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('mining-settings-sheet')), findsOneWidget);

      repository.allowSave.complete();
      await tester.binding.idle();
      await tester.pump(const Duration(milliseconds: 500));

      expect(reward(), findsNothing);
      expect(_dragMineSite(tester).mergeReward, isNull);
      expect(audio.count(GameSound.merge), 0);
      expect(
        _dragMineSite(tester).fleetDock.selectedBayId,
        DockBayId.b2,
        reason: 'staying on the site still updates the merged bay selection',
      );
    });

    testWidgets('a merge resolving under Technology updates selection without '
        'reward or cue', (tester) async {
      final repository = DelayedMiningSaveRepository();
      await repository.save(MiningSave.initial(nowUtc: _start));
      final audio = RecordingAudioManager();
      addTearDown(audio.dispose);
      await pumpShell(tester, repository: repository, audioManager: audio);
      await _enterLanding(tester);
      await _selectBay(tester, DockBayId.b1);

      repository.delayNextSave = true;
      await tester.tap(find.byKey(const ValueKey<String>('b2')));
      await repository.saveStarted.future;
      await tester.pump();

      shellHandles(tester).openTechnology();
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('mining-technology-sheet')), findsOneWidget);

      repository.allowSave.complete();
      await tester.binding.idle();
      await tester.pump(const Duration(milliseconds: 500));

      expect(reward(), findsNothing);
      expect(_dragMineSite(tester).mergeReward, isNull);
      expect(audio.count(GameSound.merge), 0);
      expect(_dragMineSite(tester).fleetDock.selectedBayId, DockBayId.b2);
    });

    testWidgets('reduced motion shows only the static tier label', (
      tester,
    ) async {
      final repository = CountingMiningSaveRepository();
      await repository.save(MiningSave.initial(nowUtc: _start));
      await pumpShell(tester, repository: repository, disableAnimations: true);
      await _enterLanding(tester);

      await mergeTap(tester, DockBayId.b1, DockBayId.b2);

      expect(reward(), findsOneWidget);
      expect(find.text('T2!'), findsOneWidget);
      expect(
        find.descendant(
          of: reward(),
          matching: find.byType(TweenAnimationBuilder<double>),
        ),
        findsNothing,
      );
      expect(
        find.descendant(of: reward(), matching: find.byType(Image)),
        findsNothing,
        reason: 'no burst under reduced motion',
      );
    });

    testWidgets('toggling reduced motion during a reward swaps to the label', (
      tester,
    ) async {
      final repository = CountingMiningSaveRepository();
      await repository.save(MiningSave.initial(nowUtc: _start));
      await pumpShell(tester, repository: repository, useViewSafeArea: true);
      addTearDown(
        tester.binding.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      await _enterLanding(tester);

      await mergeTap(tester, DockBayId.b1, DockBayId.b2);
      expect(
        find.descendant(
          of: reward(),
          matching: find.byType(TweenAnimationBuilder<double>),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(of: reward(), matching: find.byType(Image)),
        findsOneWidget,
      );

      tester.binding.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      await tester.pump();
      await tester.pump();

      expect(find.text('T2!'), findsOneWidget);
      expect(
        find.descendant(
          of: reward(),
          matching: find.byType(TweenAnimationBuilder<double>),
        ),
        findsNothing,
      );
      expect(
        find.descendant(of: reward(), matching: find.byType(Image)),
        findsNothing,
      );

      tester.binding.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures();
      await tester.pump();
      expect(
        find.descendant(
          of: reward(),
          matching: find.byType(TweenAnimationBuilder<double>),
        ),
        findsOneWidget,
      );
      await tester.pump(const Duration(milliseconds: 500));
      expect(reward(), findsNothing);
    });

    testWidgets('a second merge replaces the one live reward', (tester) async {
      final base = MiningSave.initial(nowUtc: _start);
      final repository = CountingMiningSaveRepository();
      await repository.save(
        base.copyWith(
          docks: {
            ...base.docks,
            MiningPlanetId.homeworld: {
              for (final bay in DockBayId.values) bay: RigTier.t1,
            },
          },
        ),
      );
      final audio = RecordingAudioManager();
      addTearDown(audio.dispose);
      await pumpShell(tester, repository: repository, audioManager: audio);
      await _enterLanding(tester);

      await mergeTap(tester, DockBayId.b1, DockBayId.b2);
      final first = _dragMineSite(tester).mergeReward!;

      await mergeTap(tester, DockBayId.b3, DockBayId.b4);
      final second = _dragMineSite(tester).mergeReward!;

      expect(second.sequence, greaterThan(first.sequence));
      expect(second.bayId, DockBayId.b4);
      expect(reward(), findsOneWidget);
      expect(find.text('T2!'), findsOneWidget);
      expect(audio.count(GameSound.merge), 2);
      expect(_dragMineSite(tester).fleetDock.selectedBayId, DockBayId.b4);

      await tester.pump(const Duration(milliseconds: 300));
      expect(reward(), findsOneWidget, reason: 'the replacement restarted');
      await tester.pump(const Duration(milliseconds: 200));
      expect(reward(), findsNothing);
    });

    testWidgets('leaving the site clears the reward without replay', (
      tester,
    ) async {
      final repository = CountingMiningSaveRepository();
      await repository.save(MiningSave.initial(nowUtc: _start));
      await pumpShell(tester, repository: repository);
      await _enterLanding(tester);

      await mergeTap(tester, DockBayId.b1, DockBayId.b2);
      expect(reward(), findsOneWidget);

      await tester.tap(find.byKey(const Key('mine-site-back')));
      await tester.pump();
      expect(reward(), findsNothing);

      await _enterLanding(tester);
      expect(reward(), findsNothing);
      expect(_dragMineSite(tester).mergeReward, isNull);
    });

    testWidgets('disposing the shell cancels the reward timer', (tester) async {
      final repository = CountingMiningSaveRepository();
      await repository.save(MiningSave.initial(nowUtc: _start));
      await pumpShell(tester, repository: repository);
      await _enterLanding(tester);

      await mergeTap(tester, DockBayId.b1, DockBayId.b2);
      expect(reward(), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 500));
      expect(reward(), findsNothing);
    });

    testWidgets('commissioning keeps milestone precedence and no reward', (
      tester,
    ) async {
      final repository = CountingMiningSaveRepository();
      await repository.save(nearHomeworldMasteryState(_start));
      final audio = RecordingAudioManager();
      addTearDown(audio.dispose);
      await pumpShell(tester, repository: repository, audioManager: audio);

      await deployIntoMastery(
        tester,
        MiningSiteId.graniteCrater,
        graniteCraterDeployCell,
      );

      expect(find.byKey(const Key('planet-mastery-card')), findsOneWidget);
      // The mastery card replaces the commissioned message, as before.
      expect(find.textContaining('Motherlode never runs dry'), findsNothing);
      expect(audio.count(GameSound.milestone), greaterThan(0));
      expect(audio.count(GameSound.merge), 0);
      expect(reward(), findsNothing);
    });
  });

  group('world map home view', () {
    testWidgets('the production default home view is the map', (tester) async {
      final repository = CountingMiningSaveRepository();
      await repository.save(MiningSave.initial(nowUtc: _start));
      final audio = RecordingAudioManager();
      addTearDown(audio.dispose);
      final alerts = StorageAlerts(platform: FakeStorageAlertPlatform());
      await tester.pumpWidget(
        MaterialApp(
          home: MiningShell(
            repository: repository,
            nowUtc: () => _start,
            audioManager: audio,
            storageAlerts: alerts,
          ),
        ),
      );
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      await tester.pump();

      expect(find.byKey(const Key('world-map-scroll')), findsOneWidget);
      expect(find.byKey(const Key('site-deck-scroll')), findsNothing);
    });

    testWidgets('a fresh game opens on the map and the toggle round-trips', (
      tester,
    ) async {
      final repository = CountingMiningSaveRepository();
      await repository.save(MiningSave.initial(nowUtc: _start));
      await pumpShell(
        tester,
        repository: repository,
        homeView: MiningHomeView.map,
        useViewSafeArea: true,
      );

      expect(find.byKey(const Key('world-map-scroll')), findsOneWidget);
      expect(find.byKey(const Key('site-deck-scroll')), findsNothing);

      await tester.tap(find.byKey(const Key('world-map-sites-toggle')));
      await tester.pump();
      expect(find.byKey(const Key('site-deck-scroll')), findsOneWidget);
      expect(find.byKey(const Key('world-map-scroll')), findsNothing);

      await tester.tap(find.byKey(const Key('site-deck-map-toggle')));
      await tester.pump();
      expect(find.byKey(const Key('world-map-scroll')), findsOneWidget);
      expect(find.byKey(const Key('site-deck-scroll')), findsNothing);
    });

    testWidgets('the view toggle keeps one rectangle across views', (
      tester,
    ) async {
      for (final viewport in const [Size(360, 640), Size(874, 402)]) {
        // Same shared-store drain as the message test below: the outgoing
        // shell's dispose checkpoint must land before this leg's seed.
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        await tester.pump(const Duration(milliseconds: 100));

        final repository = CountingMiningSaveRepository();
        await repository.save(MiningSave.initial(nowUtc: _start));
        await pumpShell(
          tester,
          repository: repository,
          homeView: MiningHomeView.map,
          useViewSafeArea: true,
          viewport: viewport,
          // Each leg gets a fresh shell: without a key the second
          // pumpWidget would reuse the first leg's State — including the
          // home view the toggle tap just changed.
          shellKey: ValueKey(
            'toggle-rect-${viewport.width}x${viewport.height}',
          ),
        );

        final onMap = tester.getRect(
          find.byKey(const Key('world-map-sites-toggle')),
        );
        await tester.tap(find.byKey(const Key('world-map-sites-toggle')));
        await tester.pump();
        final onSites = tester.getRect(
          find.byKey(const Key('site-deck-map-toggle')),
        );
        expect(
          onSites,
          onMap,
          reason:
              'toggle moved between views at ${viewport.width}x'
              '${viewport.height}',
        );
      }
    });

    testWidgets('the navigation keeps one rectangle across views', (
      tester,
    ) async {
      // The Map's bar must sit inside the same horizontal safe area the
      // Sites view's SafeArea gives its own: at 874x402 with 59dp side
      // insets a full-width bar shifts every target ~47dp on the switch.
      final repository = CountingMiningSaveRepository();
      await repository.save(MiningSave.initial(nowUtc: _start));
      await pumpShell(
        tester,
        repository: repository,
        homeView: MiningHomeView.map,
        useViewSafeArea: true,
        viewport: const Size(874, 402),
        safeArea: const EdgeInsets.only(left: 59, right: 59, bottom: 21),
        shellKey: const ValueKey('nav-rect-insets'),
      );

      final nav = const Key('mining-bottom-navigation');
      final firstTarget = const Key('mining-nav-siteDeck');
      final onMap = tester.getRect(find.byKey(nav));
      final firstOnMap = tester.getCenter(find.byKey(firstTarget));

      await tester.tap(find.byKey(const Key('world-map-sites-toggle')));
      await tester.pump();
      expect(find.byKey(const Key('site-deck-scroll')), findsOneWidget);

      final onSites = tester.getRect(find.byKey(nav));
      final firstOnSites = tester.getCenter(find.byKey(firstTarget));
      expect(
        onSites,
        onMap,
        reason: 'navigation moved between views at 874x402 with side insets',
      );
      expect(firstOnSites.dx, closeTo(firstOnMap.dx, .01));
      expect(firstOnSites.dy, closeTo(firstOnMap.dy, .01));
    });

    testWidgets('sheet survey, build and enter match the Site Deck taps', (
      tester,
    ) async {
      // The same three actions run twice from identical seeds — once through
      // the map's pin sheet, once through the Site Deck cards — and the
      // persisted saves are compared after each step.
      MiningSave seed() =>
          MiningSave.initial(nowUtc: _start).copyWith(cash: 1000);

      final mapRepository = CountingMiningSaveRepository();
      await mapRepository.save(seed());
      await pumpShell(
        tester,
        repository: mapRepository,
        homeView: MiningHomeView.map,
        useViewSafeArea: true,
        shellKey: const ValueKey('parity-map'),
      );

      await tester.tap(find.byKey(const Key('world-map-pin-carbonRidge')));
      await tester.pump();
      expect(find.byKey(const Key('world-map-sheet')), findsOneWidget);

      await tester.tap(find.byKey(const Key('site-card-carbonRidge-survey')));
      await tester.pump(const Duration(milliseconds: 300));
      final mapAfterSurvey = await mapRepository.load(nowUtc: _start);
      expect(
        mapAfterSurvey.state.sites[MiningSiteId.carbonRidge]!.stage,
        MiningSiteStage.surveyed,
      );
      expect(mapAfterSurvey.state.cash, 960);

      // The survey-to-build swap keeps the shipped double-tap guard armed
      // for its window, so Build waits it out like a second deliberate tap.
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.byKey(const Key('site-card-carbonRidge-build')));
      await tester.pump(const Duration(milliseconds: 300));
      final mapAfterBuild = await mapRepository.load(nowUtc: _start);
      expect(
        mapAfterBuild.state.sites[MiningSiteId.carbonRidge]!.stage,
        MiningSiteStage.built,
      );
      expect(mapAfterBuild.state.cash, 750);

      await tester.tap(find.byKey(const Key('world-map-enter-carbonRidge')));
      await tester.pump();
      expect(find.byKey(const Key('mine-site-screen')), findsOneWidget);
      final mapAfterEnter = await mapRepository.load(nowUtc: _start);
      expect(mapAfterEnter.state.activePlanetId, MiningPlanetId.homeworld);

      // Unmount and drain the map shell: its dispose checkpoint writes the
      // post-enter save on the way out, and it must land before the deck
      // leg re-seeds or the deck shell would load this leg's state.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(milliseconds: 100));

      final deckRepository = CountingMiningSaveRepository();
      await deckRepository.save(seed());
      await pumpShell(
        tester,
        repository: deckRepository,
        homeView: MiningHomeView.sites,
        useViewSafeArea: true,
        shellKey: const ValueKey('parity-deck'),
      );

      final survey = find.byKey(const Key('site-card-carbonRidge-survey'));
      await tester.ensureVisible(survey);
      await tester.pump();
      await tester.tap(survey);
      await tester.pump(const Duration(milliseconds: 300));
      final deckAfterSurvey = await deckRepository.load(nowUtc: _start);

      await tester.pump(const Duration(milliseconds: 400));
      final build = find.byKey(const Key('site-card-carbonRidge-build'));
      await tester.ensureVisible(build);
      await tester.pump();
      await tester.tap(build);
      await tester.pump(const Duration(milliseconds: 300));
      final deckAfterBuild = await deckRepository.load(nowUtc: _start);

      final enter = find.byKey(const Key('site-card-carbonRidge-enter'));
      await tester.ensureVisible(enter);
      await tester.pump();
      await tester.tap(enter);
      await tester.pump();
      expect(find.byKey(const Key('mine-site-screen')), findsOneWidget);
      final deckAfterEnter = await deckRepository.load(nowUtc: _start);

      expect(deckAfterSurvey.state, mapAfterSurvey.state);
      expect(deckAfterBuild.state, mapAfterBuild.state);
      expect(deckAfterEnter.state, mapAfterEnter.state);
    });

    testWidgets('the compact sheet pill keeps a 44dp target', (tester) async {
      final repository = CountingMiningSaveRepository();
      await repository.save(MiningSave.initial(nowUtc: _start));
      await pumpShell(
        tester,
        repository: repository,
        homeView: MiningHomeView.map,
        useViewSafeArea: true,
      );

      await tester.tap(find.byKey(const Key('world-map-pin-carbonRidge')));
      await tester.pump();
      final pill = find.byKey(const Key('site-card-carbonRidge-survey'));
      expect(pill, findsOneWidget);
      final size = tester.getSize(pill);
      expect(size.width, greaterThanOrEqualTo(44));
      expect(size.height, greaterThanOrEqualTo(44));
    });

    testWidgets('back from a mine returns to the map centred on the site', (
      tester,
    ) async {
      final repository = CountingMiningSaveRepository();
      await repository.save(deployedCarbonRidgeState(_start));
      await pumpShell(
        tester,
        repository: repository,
        homeView: MiningHomeView.map,
        useViewSafeArea: true,
      );

      await tester.tap(find.byKey(const Key('world-map-pin-carbonRidge')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('world-map-enter-carbonRidge')));
      await tester.pump();
      expect(find.byKey(const Key('mine-site-screen')), findsOneWidget);

      await tester.tap(find.byKey(const Key('mine-site-back')));
      await tester.pump();
      for (var i = 0; i < 3; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }

      expect(find.byKey(const Key('world-map-scroll')), findsOneWidget);
      final canvas = tester.getRect(find.byKey(const Key('world-map-canvas')));
      final pin = tester.getCenter(
        find.byKey(const Key('world-map-pin-carbonRidge')),
      );
      expect(pin.dx, closeTo(canvas.center.dx, 1));
    });

    testWidgets('back from a mine returns to the Sites view the player left', (
      tester,
    ) async {
      final repository = CountingMiningSaveRepository();
      await repository.save(deployedCarbonRidgeState(_start));
      await pumpShell(
        tester,
        repository: repository,
        homeView: MiningHomeView.map,
        useViewSafeArea: true,
      );
      await tester.tap(find.byKey(const Key('world-map-sites-toggle')));
      await tester.pump();
      expect(find.byKey(const Key('site-deck-scroll')), findsOneWidget);

      final enter = find.byKey(const Key('site-card-carbonRidge-enter'));
      await tester.ensureVisible(enter);
      await tester.pump();
      await tester.tap(enter);
      await tester.pump();
      expect(find.byKey(const Key('mine-site-screen')), findsOneWidget);

      await tester.tap(find.byKey(const Key('mine-site-back')));
      await tester.pump();
      await tester.pump();

      expect(find.byKey(const Key('site-deck-scroll')), findsOneWidget);
      expect(find.byKey(const Key('world-map-scroll')), findsNothing);
    });

    testWidgets('a pin turns FULL on the one-second refresh', (tester) async {
      final clock = TestClock(_start);
      final content = MiningContentRegistry.stellarMining();
      final capacity =
          SiteDeckView.from(
                state: deployedLandingState(_start),
                content: content,
                isBusy: false,
              ).sites
              .firstWhere((card) => card.id == MiningSiteId.landingBasin)
              .capacity;
      final repository = CountingMiningSaveRepository();
      await repository.save(deployedLandingState(_start, cargo: capacity - 1));
      await pumpShell(
        tester,
        repository: repository,
        clock: clock,
        homeView: MiningHomeView.map,
        useViewSafeArea: true,
      );

      expect(
        find.byKey(const Key('world-map-pin-landingBasin-tag')),
        findsNothing,
      );
      await pumpMiningTick(tester, clock, elapsed: const Duration(minutes: 5));
      final tag = find.byKey(const Key('world-map-pin-landingBasin-tag'));
      expect(tag, findsOneWidget);
      expect(
        tester
            .widget<Text>(find.descendant(of: tag, matching: find.byType(Text)))
            .data,
        'FULL',
      );
    });

    testWidgets('returning to Homeworld centres the map on the first site', (
      tester,
    ) async {
      final repository = CountingMiningSaveRepository();
      await repository.save(deployedFrozenBasinState(_start));
      await pumpShell(
        tester,
        repository: repository,
        homeView: MiningHomeView.map,
        useViewSafeArea: true,
      );

      // Lunar Frontier has no map: the Site Deck shows with no toggle.
      expect(find.byKey(const Key('site-deck-scroll')), findsOneWidget);
      expect(find.byKey(const Key('world-map-scroll')), findsNothing);
      expect(find.byKey(const Key('site-deck-map-toggle')), findsNothing);

      final enter = find.byKey(const Key('site-card-frozenBasin-enter'));
      await tester.ensureVisible(enter);
      await tester.pump();
      await tester.tap(enter);
      await tester.pump();
      expect(find.byKey(const Key('mine-site-screen')), findsOneWidget);
      await tester.tap(find.byKey(const Key('mine-site-back')));
      await tester.pump();
      await tester.pump();

      await tester.tap(find.byKey(const Key('mining-nav-starMap')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('star-map-node-homeworld')));
      await tester.pump();
      final travel = find.byKey(const Key('mining-star-map-travel-homeworld'));
      await tester.ensureVisible(travel);
      await tester.tap(travel);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.byKey(const Key('mining-nav-siteDeck')));
      await tester.pump();
      for (var i = 0; i < 3; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }

      expect(find.byKey(const Key('world-map-scroll')), findsOneWidget);
      final canvas = tester.getRect(find.byKey(const Key('world-map-canvas')));
      final pin = tester.getCenter(
        find.byKey(const Key('world-map-pin-landingBasin')),
      );
      expect(pin.dx, closeTo(canvas.center.dx, 1));
    });

    testWidgets('a relaunch centres the map on the first site', (tester) async {
      final repository = CountingMiningSaveRepository();
      await repository.save(finalPlanetMasteredState(_start));
      await pumpShell(
        tester,
        repository: repository,
        homeView: MiningHomeView.map,
        useViewSafeArea: true,
      );

      // The final planet has no map; travel to Homeworld first.
      await tester.tap(find.byKey(const Key('mining-nav-starMap')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('star-map-node-homeworld')));
      await tester.pump();
      final travel = find.byKey(const Key('mining-star-map-travel-homeworld'));
      await tester.ensureVisible(travel);
      await tester.tap(travel);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.byKey(const Key('mining-nav-siteDeck')));
      await tester.pump();
      for (var i = 0; i < 3; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.byKey(const Key('world-map-scroll')), findsOneWidget);

      await tester.tap(find.byKey(const Key('world-map-pin-carbonRidge')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('world-map-enter-carbonRidge')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('mine-site-back')));
      await tester.pump();
      for (var i = 0; i < 3; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }

      await tester.tap(find.byKey(const Key('mining-nav-starMap')));
      await tester.pump();
      final action = find.byKey(const Key('star-map-relaunch-action'));
      await tester.ensureVisible(action);
      await tester.pump();
      await tester.tap(action);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const Key('relaunch-confirm')));
      await tester.tap(find.byKey(const Key('relaunch-confirm')));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.byKey(const Key('world-map-scroll')), findsOneWidget);
      final canvas = tester.getRect(find.byKey(const Key('world-map-canvas')));
      final pin = tester.getCenter(
        find.byKey(const Key('world-map-pin-landingBasin')),
      );
      expect(pin.dx, closeTo(canvas.center.dx, 1));
    });

    testWidgets('map messages stay clear of the slot in both orientations', (
      tester,
    ) async {
      // The narrow square is compact landscape for the map-capable home,
      // where the map starts at scroll offset zero: only pins inside the
      // 360-wide initial window are tappable, so this leg opens Carbon
      // Ridge (Landing Basin sits past the right edge until the user
      // scrolls).
      for (final (viewport, pin) in const [
        (Size(360, 640), 'landingBasin'),
        (Size(874, 402), 'landingBasin'),
        (Size(360, 360), 'carbonRidge'),
      ]) {
        // Every repository shares one persisted store, and the outgoing
        // shell's dispose checkpoint writes its own state on the way out.
        // Unmount and drain it before re-seeding, or the checkpoint lands
        // after this save and the next shell loads the previous leg's
        // post-sale state instead of the fixture.
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        await tester.pump(const Duration(milliseconds: 100));

        final repository = CountingMiningSaveRepository();
        await repository.save(deployedLandingState(_start, cargo: 510));
        await pumpShell(
          tester,
          repository: repository,
          homeView: MiningHomeView.map,
          useViewSafeArea: true,
          viewport: viewport,
          // Fresh shell per leg: the first leg leaves the pin sheet open
          // and an unkeyed reuse would keep it selected.
          shellKey: ValueKey('map-msg-${viewport.width}x${viewport.height}'),
        );

        await tester.tap(find.byKey(Key('world-map-pin-$pin')));
        await tester.pump();
        final sheet = tester.getRect(find.byKey(const Key('world-map-sheet')));
        await tester.tap(find.byKey(const Key('site-deck-sell')));
        await tester.pump(const Duration(milliseconds: 300));

        final panel = tester.getRect(
          find.byKey(const Key('mining-result-panel')),
        );
        final canvas = tester.getRect(
          find.byKey(const Key('world-map-canvas')),
        );
        // The map-capable home shares the map's orientation rule, so a
        // narrow square takes the landscape bounds even though its sides
        // are equal.
        final portrait = !worldMapUsesLandscape(viewport, EdgeInsets.zero);
        if (portrait) {
          expect(
            panel.top,
            greaterThanOrEqualTo(canvas.top - .5),
            reason: 'panel covers the header at $viewport',
          );
          expect(
            panel.bottom,
            lessThanOrEqualTo(sheet.top + .5),
            reason: 'panel reaches the slot at $viewport',
          );
        } else {
          expect(
            panel.left,
            greaterThanOrEqualTo(sheet.right - .5),
            reason: 'panel reaches the slot at $viewport',
          );
          // The panel starts below the landscape header row — the shell's
          // mapPanelTop is pad.top + header + 8, and this leg's safe area
          // is zero.
          expect(
            panel.top,
            closeTo(worldMapLandscapeHeaderHeight + 8, .5),
            reason: 'panel covers the landscape header at $viewport',
          );
          // The constant above pins the spec contract; this one guards the
          // safety invariant against the rendered header. They differ at
          // compact widths, where the header shrinks to 60dp and the panel
          // keeps the spec-fixed 82dp top: the panel may sit lower than the
          // compact header requires, but it must never overlap whichever
          // header actually rendered.
          final header = tester.getRect(find.byType(SiteDeckLandscapeHeader));
          expect(
            panel.top,
            greaterThanOrEqualTo(header.bottom + 8 - .5),
            reason: 'panel overlaps the rendered landscape header at $viewport',
          );
          final nav = tester.getRect(
            find.byKey(const Key('mining-bottom-navigation')),
          );
          expect(
            panel.bottom,
            lessThanOrEqualTo(nav.top + .5),
            reason: 'panel dips into the navigation at $viewport',
          );
        }
      }
    });

    testWidgets('a map message still shows a line at 360x640 text 1.3', (
      tester,
    ) async {
      final repository = CountingMiningSaveRepository();
      await repository.save(deployedLandingState(_start, cargo: 510));
      await pumpShell(
        tester,
        repository: repository,
        homeView: MiningHomeView.map,
        useViewSafeArea: true,
        viewport: const Size(360, 640),
        textScale: 1.3,
      );

      await tester.tap(find.byKey(const Key('site-deck-sell')));
      await tester.pump(const Duration(milliseconds: 300));

      final panel = find.byKey(const Key('mining-result-panel'));
      expect(panel, findsOneWidget);
      final text = find.descendant(of: panel, matching: find.byType(Text));
      final paragraph = tester.renderObject<RenderParagraph>(text.first);
      expect(
        paragraph.didExceedMaxLines,
        isFalse,
        reason: 'the whole sale line must paint at 360x640 text 1.3',
      );
      // One scaled line's height, measured with the panel's own metrics:
      // the rendered text must be at least that tall to show a full line.
      final lineHeight = MiningShell.measureMessageHeight(
        'S',
        panelWidth: tester.getSize(panel).width,
        textScaler: const TextScaler.linear(1.3),
      );
      expect(
        tester.getSize(text.first).height,
        greaterThanOrEqualTo(lineHeight - .5),
        reason: 'a complete scaled line must be visible',
      );

      // Unmount and drain this shell before re-seeding: its dispose
      // checkpoint writes the post-sale save on the way out.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(milliseconds: 100));

      // The longest authored message at a scale that cannot fit the
      // slot-free band forces the portrait fallback: the panel extends
      // toward the navigation instead of ellipsizing away.
      SharedPreferences.setMockInitialValues({
        MiningSaveRepository.saveKey: '{ malformed mining json',
      });
      await pumpShell(
        tester,
        repository: CountingMiningSaveRepository(),
        homeView: MiningHomeView.map,
        useViewSafeArea: true,
        viewport: const Size(360, 640),
        textScale: 2.0,
        pumpCycles: 12,
        shellKey: const ValueKey('map-msg-large-text'),
      );

      final recovery = find.text(
        'Mining progress could not be loaded, so a fresh mining save was '
        'started.',
      );
      expect(recovery, findsOneWidget);
      final fallbackPanel = tester.getRect(
        find.byKey(const Key('mining-result-panel')),
      );
      final canvasBottom = tester
          .getRect(find.byKey(const Key('world-map-canvas')))
          .bottom;
      expect(
        fallbackPanel.bottom,
        greaterThan(canvasBottom),
        reason: 'the panel must use the run below the slot-free band',
      );
      final navTop = tester
          .getRect(find.byKey(const Key('mining-bottom-navigation')))
          .top;
      expect(
        fallbackPanel.bottom,
        lessThanOrEqualTo(navTop + .5),
        reason: 'the panel must stay clear of the navigation',
      );
      final recoveryParagraph = tester.renderObject<RenderParagraph>(recovery);
      expect(
        recoveryParagraph.didExceedMaxLines,
        isFalse,
        reason: 'every scaled line of the recovery notice must paint',
      );
      // didExceedMaxLines cannot see clipping, so prove geometrically that
      // the first laid-out line is fully visible: the union of every box the
      // engine places on the paragraph's topmost line must sit inside the
      // paragraph's render bounds, inside the panel's live inner content
      // rect, and inside the exact intersection of every ancestor paint clip
      // with the test viewport.
      final panelWidget = tester.widget<Container>(
        find.byKey(const Key('mining-result-panel')),
      );
      final contentInsets = panelWidget.padding!
          .add(panelWidget.decoration!.padding)
          .resolve(TextDirection.ltr);
      final panelContent = Rect.fromLTRB(
        fallbackPanel.left + contentInsets.left,
        fallbackPanel.top + contentInsets.top,
        fallbackPanel.right - contentInsets.right,
        fallbackPanel.bottom - contentInsets.bottom,
      );
      final viewport = tester.view.physicalSize / tester.view.devicePixelRatio;
      _expectFirstLineVisible(
        recoveryParagraph,
        panelContent: panelContent,
        viewportSize: viewport,
      );
    });

    testWidgets('the first-line visibility check fails on a real clip', (
      tester,
    ) async {
      // Control: a ClipRect that does not cut the line passes the same
      // helper the fallback assertion uses.
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Center(child: ClipRect(child: Text('one whole first line'))),
          ),
        ),
      );
      _expectFirstLineVisible(
        tester.renderObject<RenderParagraph>(find.byType(Text)),
        panelContent: tester.getRect(find.byType(ClipRect)),
        viewportSize: tester.view.physicalSize / tester.view.devicePixelRatio,
      );

      // A clipper whose rect ends halfway down cuts the first line, so the
      // helper must fail rather than pass on approximate bounds.
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: ClipRect(
                clipper: const _TopHalfClip(),
                child: const Text('one whole first line'),
              ),
            ),
          ),
        ),
      );
      expect(
        () => _expectFirstLineVisible(
          tester.renderObject<RenderParagraph>(find.byType(Text)),
          panelContent: tester.getRect(find.byType(ClipRect)),
          viewportSize: tester.view.physicalSize / tester.view.devicePixelRatio,
        ),
        throwsA(isA<TestFailure>()),
      );
    });

    testWidgets(
      'the first-line visibility check fails closed on unverified paint',
      (tester) async {
        // A custom render object whose paint clips the child to the top half
        // without overriding describeApproximatePaintClip: the null probe must
        // not be trusted, so the unverified type fails closed even though the
        // probe reports no clip.
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Center(
                child: _SecretClip(child: const Text('one whole first line')),
              ),
            ),
          ),
        );
        final secretBox = tester.renderObject<_SecretClipBox>(
          find.byType(_SecretClip),
        );
        expect(
          secretBox.describeApproximatePaintClip(secretBox.child!),
          isNull,
          reason: 'the probe reports no clip while paint clips the first line',
        );
        expect(
          () => _expectFirstLineVisible(
            tester.renderObject<RenderParagraph>(find.byType(Text)),
            panelContent: tester.getRect(find.byType(_SecretClip)),
            viewportSize:
                tester.view.physicalSize / tester.view.devicePixelRatio,
          ),
          throwsA(
            predicate<TestFailure>(
              (failure) => failure.message?.contains('_SecretClipBox') ?? false,
              'fails closed on the unverified clipper',
            ),
          ),
        );

        // A ShaderMask can hide the first line anywhere inside its bounds, so
        // no ShaderMask ancestor is ever treated as verified.
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Center(
                child: ShaderMask(
                  shaderCallback: (rect) => const LinearGradient(
                    colors: [Colors.transparent, Colors.transparent],
                  ).createShader(rect),
                  child: const Text('one whole first line'),
                ),
              ),
            ),
          ),
        );
        expect(
          () => _expectFirstLineVisible(
            tester.renderObject<RenderParagraph>(find.byType(Text)),
            panelContent: tester.getRect(find.byType(ShaderMask)),
            viewportSize:
                tester.view.physicalSize / tester.view.devicePixelRatio,
          ),
          throwsA(
            predicate<TestFailure>(
              (failure) =>
                  failure.message?.contains('RenderShaderMask') ?? false,
              'fails closed on the unverifiable mask',
            ),
          ),
        );
      },
    );

    testWidgets(
      'the first-line visibility check verifies stack clips and rejects '
      'clipping decorations',
      (tester) async {
        final viewport =
            tester.view.physicalSize / tester.view.devicePixelRatio;
        final viewportContent = Offset.zero & viewport;

        // A Stack clips only layout overflow, not paint overflow: the
        // FractionalTranslation moves the first line outside the stack's
        // bounds while the child's layout stays inside, and the engine
        // really does paint it there — so the line is visible and the
        // check passes.
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Center(
                child: Stack(
                  children: [
                    FractionalTranslation(
                      translation: const Offset(0.5, 0),
                      child: const Text('one whole first line'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
        _expectFirstLineVisible(
          tester.renderObject<RenderParagraph>(find.byType(Text)),
          panelContent: viewportContent,
          viewportSize: viewport,
        );

        // A positioned child whose layout overflows the stack gets the real
        // bounds clip: the first line sits outside it but inside the
        // viewport, so the check must fail on the clip — the content rect is
        // the whole viewport here, so it cannot be the cause.
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Center(
                child: SizedBox(
                  width: 120,
                  height: 40,
                  child: Stack(
                    children: [
                      Positioned(
                        left: -30,
                        top: 4,
                        width: 360,
                        child: const Text('one whole first line'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
        expect(
          () => _expectFirstLineVisible(
            tester.renderObject<RenderParagraph>(find.byType(Text)),
            panelContent: viewportContent,
            viewportSize: viewport,
          ),
          throwsA(
            predicate<TestFailure>(
              (failure) =>
                  failure.message?.contains('ancestor paint clip') ?? false,
              'fails on the stack layout-overflow clip',
            ),
          ),
        );

        // The same overflow with Clip.none applies no clip at all, proving
        // the failure above comes from the stack's real clip.
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Center(
                child: SizedBox(
                  width: 120,
                  height: 40,
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      Positioned(
                        left: -30,
                        top: 4,
                        width: 360,
                        child: const Text('one whole first line'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
        _expectFirstLineVisible(
          tester.renderObject<RenderParagraph>(find.byType(Text)),
          panelContent: viewportContent,
          viewportSize: viewport,
        );

        // A decoration painter can clip the canvas without saving, hiding
        // the child it decorates. RenderDecoratedBox cannot describe that
        // clip, so anything but a verified background BoxDecoration fails
        // closed.
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Center(
                child: DecoratedBox(
                  decoration: const _TopHalfClipDecoration(),
                  child: const Text('one whole first line'),
                ),
              ),
            ),
          ),
        );
        expect(
          () => _expectFirstLineVisible(
            tester.renderObject<RenderParagraph>(find.byType(Text)),
            panelContent: viewportContent,
            viewportSize: viewport,
          ),
          throwsA(
            predicate<TestFailure>(
              (failure) =>
                  failure.message?.contains('RenderDecoratedBox') ?? false,
              'fails closed on the clipping decoration',
            ),
          ),
        );
      },
    );
  });
}

/// Whether [outer] fully contains [inner], allowing half a pixel of layout
/// slack for floating-point noise.
bool _rectContains(Rect outer, Rect inner) =>
    inner.left >= outer.left - .5 &&
    inner.top >= outer.top - .5 &&
    inner.right <= outer.right + .5 &&
    inner.bottom <= outer.bottom + .5;

/// [local], expressed in [node]'s coordinate space, mapped to global
/// coordinates through the node's paint transform.
Rect _globalBounds(RenderBox node, Rect local) => Rect.fromPoints(
  node.localToGlobal(local.topLeft),
  node.localToGlobal(local.bottomRight),
);

/// Boxes whose tops differ from the first line's by at most this much count
/// as the same line; real line spacing is far larger.
const double _sameLineTopEpsilon = 0.5;

/// Asserts that the first laid-out line of [paragraph] is fully visible: the
/// union of every box the engine places on its topmost line must be
/// contained in the paragraph's render bounds, in [panelContent], and in the
/// exact intersection of every ancestor paint clip with [viewportSize].
void _expectFirstLineVisible(
  RenderParagraph paragraph, {
  required Rect panelContent,
  required Size viewportSize,
}) {
  final firstLine = _firstLineGlobalBounds(paragraph);
  final paragraphBounds = paragraph.localToGlobal(Offset.zero) & paragraph.size;
  expect(
    _rectContains(paragraphBounds, firstLine),
    isTrue,
    reason: 'the first line must fit inside the paragraph bounds',
  );
  expect(
    _rectContains(panelContent, firstLine),
    isTrue,
    reason: 'the first line must fit inside the panel content rect',
  );
  final effectiveClip = _effectiveClipBounds(paragraph, viewportSize);
  expect(
    _rectContains(effectiveClip, firstLine),
    isTrue,
    reason: 'the first line must survive every ancestor paint clip',
  );
}

/// The union, in global coordinates, of every laid-out box on [paragraph]'s
/// first line. `BoxHeightStyle.max` gives every box on a line the same line
/// top and bottom, so grouping by top within [_sameLineTopEpsilon] selects
/// exactly the first line's boxes — however many runs the engine split it
/// into — and their union is the real first-line bounds, with no nominal
/// line-height estimate.
Rect _firstLineGlobalBounds(RenderParagraph paragraph) {
  final plainText = paragraph.text.toPlainText();
  final boxes = paragraph.getBoxesForSelection(
    TextSelection(baseOffset: 0, extentOffset: plainText.length),
    boxHeightStyle: BoxHeightStyle.max,
  );
  expect(boxes, isNotEmpty, reason: 'the text must lay out boxes');
  final firstTop = boxes.map((box) => box.top).reduce((a, b) => a < b ? a : b);
  final firstLineBoxes = boxes
      .where((box) => box.top - firstTop <= _sameLineTopEpsilon)
      .toList();
  var union = firstLineBoxes.first.toRect();
  for (final box in firstLineBoxes.skip(1)) {
    union = union.expandToInclude(box.toRect());
  }
  return _globalBounds(paragraph, union);
}

/// The intersection of the root [viewportSize] with the exact paint clip of
/// every ancestor of [node], in global coordinates. Ancestors that provably
/// do not clip contribute nothing, so the viewport alone is the bound when
/// no intermediate clip exists. [childOnPath] tracks the descendant of each
/// ancestor that leads to [node], for clip probes that are child-specific.
Rect _effectiveClipBounds(RenderObject node, Size viewportSize) {
  var clip = Offset.zero & viewportSize;
  var childOnPath = node;
  var ancestor = node.parent;
  while (ancestor is RenderObject) {
    final globalClip = _exactGlobalClip(ancestor, childOnPath);
    if (globalClip != null) {
      clip = clip.intersect(globalClip);
    }
    childOnPath = ancestor;
    ancestor = ancestor.parent;
  }
  return clip;
}

/// Render objects whose paint provably never clips their child, verified
/// against the pinned Flutter SDK: each either has no `paint` override or its
/// paint only draws decorations, offsets or alpha around the child. Matched
/// by exact `runtimeType` identity — an `is` check would also trust subclasses
/// that can override `paint`.
const Set<Type> _nonClippingTypes = <Type>{
  RenderAbsorbPointer,
  RenderAnimatedOpacity,
  RenderConstrainedBox,
  RenderCustomMultiChildLayoutBox,
  RenderCustomPaint,
  RenderFractionalTranslation,
  RenderIgnorePointer,
  RenderOffstage,
  RenderPadding,
  RenderPointerListener,
  RenderPositionedBox,
  RenderRepaintBoundary,
  RenderSemanticsAnnotations,
  RenderTapRegionSurface,
};

/// Private framework render objects verified the same way, matched by exact
/// `runtimeType` name because a test cannot reference the private types.
const Set<String> _nonClippingTypeNames = <String>{
  '_RenderColoredBox',
  '_RenderInkFeatures',
  '_ReusableRenderView',
};

/// Clip-capable private render objects whose paint clip is exactly the
/// render bounds (`Offset.zero & size`) whenever `clipBehavior != Clip.none`,
/// verified in the pinned SDK. Only the types the controlled panel ancestor
/// chain actually contains are listed — generalized bounds clippers that
/// never appear there are not maintained. `RenderViewport` and
/// `RenderShrinkWrappingViewport` stay absent on purpose: their children are
/// always slivers, so a box descendant can never reach them without a
/// sliver failing closed first. Matched by exact `runtimeType` name because
/// a test cannot reference the private types — a deliberately colliding
/// private name is the documented residual limitation of this controlled-
/// tree oracle, not a claim about arbitrary render trees.
const Set<String> _boundsClipTypeNames = <String>{'_RenderTheater'};

/// `_RenderCustomClip` subclasses whose paint clips only when
/// `clipBehavior != Clip.none`, to a shape that is not a plain rect.
const Set<Type> _nonRectClipTypes = <Type>{
  RenderClipOval,
  RenderClipPath,
  RenderClipRRect,
  RenderClipRSuperellipse,
  RenderPhysicalShape,
};

/// The exact paint clip [ancestor] applies to [childOnPath], mapped to
/// global coordinates, or null when [ancestor] provably does not clip.
///
/// Every ancestor must be verified against the pinned Flutter SDK: either an
/// exact runtime type whose paint never clips its child, or an exact clip
/// type whose rectangular clip can be evaluated. [RenderStack] alone may
/// answer through the framework's own `describeApproximatePaintClip`, and
/// only with null or exactly its bounds rect — its paint clips solely on
/// layout overflow, never on paint overflow. Anything unverified — custom
/// render objects, subclasses of trusted types, [RenderShaderMask] (whose
/// shader can hide the first line anywhere inside its bounds),
/// non-rectangular clips, slivers, and decorations that are not a
/// background [BoxDecoration] — fails closed with a [TestFailure].
Rect? _exactGlobalClip(RenderObject ancestor, RenderObject childOnPath) {
  final type = ancestor.runtimeType;
  final typeName = type.toString();

  if (_nonClippingTypes.contains(type) ||
      _nonClippingTypeNames.contains(typeName)) {
    return null;
  }

  if (type == RenderClipRect) {
    final clipRect = ancestor as RenderClipRect;
    if (clipRect.clipBehavior == Clip.none) {
      return null;
    }
    // The same expression RenderClipRect._updateClip uses for its paint clip.
    return _globalBounds(
      clipRect,
      clipRect.clipper?.getClip(clipRect.size) ?? (Offset.zero & clipRect.size),
    );
  }

  if (type == RenderPhysicalModel) {
    final model = ancestor as RenderPhysicalModel;
    if (model.clipBehavior == Clip.none) {
      return null;
    }
    // An active clipBehavior clips to an RRect, which is exactly the bounds
    // rect only for a rectangular shape with zero border radius and no
    // custom clipper; anything else is not rectangular.
    if (model.clipper == null &&
        model.shape == BoxShape.rectangle &&
        _hasZeroBorderRadius(model.borderRadius)) {
      return _globalBounds(model, Offset.zero & model.size);
    }
    throw TestFailure(
      'cannot evaluate the exact paint clip of RenderPhysicalModel '
      '(shape=${model.shape}, borderRadius=${model.borderRadius}, '
      'clipper=${model.clipper == null ? 'none' : model.clipper.runtimeType})',
    );
  }

  if (type == RenderShaderMask) {
    throw TestFailure(
      'cannot verify the paint clip of RenderShaderMask: its shader can hide '
      'the first line anywhere inside the mask bounds',
    );
  }

  if (type == RenderStack) {
    final stack = ancestor as RenderStack;
    // The framework's own probe reports the stack's clip in its local
    // coordinates: null when clipBehavior is Clip.none or no positioned
    // child's layout overflowed, otherwise exactly the stack bounds.
    final clip = stack.describeApproximatePaintClip(childOnPath);
    if (clip == null) {
      return null;
    }
    final bounds = Offset.zero & stack.size;
    if (clip != bounds) {
      throw TestFailure(
        'cannot evaluate the exact paint clip of RenderStack: '
        'describeApproximatePaintClip returned $clip, expected $bounds',
      );
    }
    return _globalBounds(stack, clip);
  }

  if (type == RenderDecoratedBox) {
    final decorated = ancestor as RenderDecoratedBox;
    // Only a background BoxDecoration is verified: its painter draws color,
    // gradient, image, border and shadows with balanced clips that never
    // reach the child. Any other Decoration — or a foreground one, which
    // paints after the child — can hide the first line, so fail closed.
    if (decorated.position == DecorationPosition.background &&
        decorated.decoration.runtimeType == BoxDecoration) {
      return null;
    }
    throw TestFailure(
      'cannot verify the paint clip of RenderDecoratedBox '
      '(position=${decorated.position}, '
      'decoration=${decorated.decoration.runtimeType})',
    );
  }

  if (_boundsClipTypeNames.contains(typeName)) {
    if (_clipBehaviorOf(ancestor) == Clip.none) {
      return null;
    }
    final box = ancestor as RenderBox;
    return _globalBounds(box, Offset.zero & box.size);
  }

  if (_nonRectClipTypes.contains(type)) {
    if (_clipBehaviorOf(ancestor) == Clip.none) {
      return null;
    }
    throw TestFailure('cannot evaluate the exact paint clip of $type');
  }

  throw TestFailure('cannot verify the paint clip of $type above the text');
}

/// The `clipBehavior` of [ancestor], which must be a clip-capable type
/// already verified by exact runtime type. Read dynamically because the
/// verified clip types share no public `clipBehavior` interface — the
/// declaring class is private.
Clip _clipBehaviorOf(RenderObject ancestor) =>
    (ancestor as dynamic).clipBehavior as Clip;

/// Whether [borderRadius] resolves to zero radii; [RenderPhysicalModel]
/// treats null as [BorderRadius.zero].
bool _hasZeroBorderRadius(BorderRadius? borderRadius) =>
    borderRadius == null ||
    (borderRadius.topLeft == Radius.zero &&
        borderRadius.topRight == Radius.zero &&
        borderRadius.bottomLeft == Radius.zero &&
        borderRadius.bottomRight == Radius.zero);

/// A clipper whose rect covers only the top half, cutting any one-line
/// child.
class _TopHalfClip extends CustomClipper<Rect> {
  const _TopHalfClip();

  @override
  Rect getClip(Size size) => Rect.fromLTWH(0, 0, size.width, size.height / 2);

  @override
  bool shouldReclip(covariant CustomClipper<Rect> oldClipper) => false;
}

/// A decoration whose painter clips the canvas to the top half of the box
/// without saving, hiding the lower half of whatever the box paints next —
/// its child included. [RenderDecoratedBox] cannot describe that clip, so
/// the oracle must fail closed on it.
class _TopHalfClipDecoration extends Decoration {
  const _TopHalfClipDecoration();

  @override
  BoxPainter createBoxPainter([VoidCallback? onChanged]) =>
      const _TopHalfClipPainter();
}

/// The painter for [_TopHalfClipDecoration]: a bare `clipRect` with no
/// matching save, so the clip survives onto the child's paint.
class _TopHalfClipPainter extends BoxPainter {
  const _TopHalfClipPainter();

  @override
  void paint(Canvas canvas, Offset offset, ImageConfiguration configuration) {
    final size = configuration.size!;
    canvas.clipRect(offset & Size(size.width, size.height / 2));
  }
}

/// Wraps its child in [_SecretClipBox].
class _SecretClip extends SingleChildRenderObjectWidget {
  const _SecretClip({super.child});

  @override
  RenderObject createRenderObject(BuildContext context) => _SecretClipBox();

  @override
  void updateRenderObject(
    BuildContext context,
    covariant _SecretClipBox renderObject,
  ) {}
}

/// A render object that clips its child to the top half in `paint` without
/// overriding `describeApproximatePaintClip`, so the framework's clip probe
/// reports no clip while the first line is actually cut.
class _SecretClipBox extends RenderProxyBox {
  @override
  void paint(PaintingContext context, Offset offset) {
    final child = this.child;
    if (child == null) {
      return;
    }
    context.pushClipRect(
      needsCompositing,
      offset,
      Rect.fromLTWH(0, 0, size.width, size.height / 2),
      (PaintingContext ctx, Offset childOffset) =>
          ctx.paintChild(child, childOffset),
      clipBehavior: Clip.hardEdge,
    );
  }
}

/// Positions [top]'s row at the clear band's top so a nearby [bottom] row and
/// both cells stay reachable in one viewport.
Future<void> _revealGridPair(
  WidgetTester tester,
  MiningGridCell top,
  MiningGridCell bottom,
) async {
  final mapRect = tester.getRect(find.byKey(const Key('mining-grid-map')));
  final cargo = find.byKey(const Key('mine-site-cargo'));
  final sell = find.byKey(const Key('mine-site-sell'));
  var clearTop = mapRect.top + 8;
  if (tester.any(cargo)) {
    clearTop = math.max(clearTop, tester.getRect(cargo).bottom + 8);
  }
  final back = find.byKey(const Key('mine-site-back'));
  if (tester.any(back)) {
    clearTop = math.max(clearTop, tester.getRect(back).bottom + 8);
  }
  var clearBottom = mapRect.bottom - 12;
  if (tester.any(sell)) {
    clearBottom = math.min(clearBottom, tester.getRect(sell).top - 2);
  }
  final position = _mapScrollPosition(tester);
  final surface = tester.getRect(find.byKey(const Key('mining-grid-surface')));
  final scale = surface.width / miningGridSceneWidth;
  final size = miningGridCellSize * scale;
  final desiredTop = clearTop + 2;
  final currentTop = surface.top + top.y * size;
  position.jumpTo(position.pixels + currentTop - desiredTop);
  await tester.pump();
  final after = tester.getRect(find.byKey(const Key('mining-grid-surface')));
  for (final cell in [top, bottom]) {
    final cellTop = after.top + cell.y * size;
    expect(cellTop, greaterThanOrEqualTo(clearTop - .5), reason: '$cell top');
    expect(
      cellTop + size,
      lessThanOrEqualTo(clearBottom + .5),
      reason: '$cell bottom',
    );
  }
}

ScrollPosition _mapScrollPosition(WidgetTester tester) {
  final scrollable = find.descendant(
    of: find.byKey(const Key('mining-grid-map')),
    matching: find.byType(Scrollable),
  );
  return tester.state<ScrollableState>(scrollable.first).position;
}

Offset _gridCellPoint(WidgetTester tester, MiningGridCell cell) {
  final surface = tester.getRect(find.byKey(const Key('mining-grid-surface')));
  final scale = surface.width / miningGridSceneWidth;
  final size = miningGridCellSize * scale;
  return surface.topLeft + Offset((cell.x + .5) * size, (cell.y + .5) * size);
}

/// Whether [cell] sits fully inside the map and clear of every Mine Site
/// control, the Sell column and the depth rail, so it can be long-pressed or
/// dropped on. Keys absent in the current orientation are skipped.
void _expectGridCellClearOfChrome(WidgetTester tester, MiningGridCell cell) {
  final rect = gridCellRect(tester, cell);
  final map = tester
      .getRect(find.byKey(const Key('mining-grid-map')))
      .inflate(.01);
  expect(
    map.contains(rect.topLeft) && map.contains(rect.bottomRight),
    isTrue,
    reason: '$cell $rect leaves the map $map',
  );
  final sell = find
      .ancestor(
        of: find.byKey(const Key('mine-site-sell')),
        matching: find.byType(Column),
      )
      .first;
  for (final chrome in [
    for (final key in const [
      'mining-cash-chip',
      'mine-site-back',
      'mine-site-cargo',
      'fleet-dock',
      'mining-bottom-navigation',
      'mine-site-toolbar',
      'mine-site-right-rail',
      'mining-depth-rail',
    ])
      if (tester.any(find.byKey(Key(key))))
        tester.getRect(find.byKey(Key(key))),
    tester.getRect(sell),
  ]) {
    expect(rect.overlaps(chrome), isFalse, reason: '$cell $rect vs $chrome');
  }
}

/// Scrolls [cell] into the map's clear band and returns a point inside it,
/// clear of the depth rail, for a real drag release.
Future<Offset> _revealGridCell(WidgetTester tester, MiningGridCell cell) async {
  final map = find.byKey(const Key('mining-grid-map'));
  final initialFrame = find.byKey(
    const Key('mining-grid-initial-frame-opacity'),
  );
  for (var i = 0; i < 2; i++) {
    if (tester.widget<Opacity>(initialFrame).opacity == 1) break;
    await tester.pump();
  }
  final scrollable = find
      .descendant(of: map, matching: find.byType(Scrollable))
      .first;
  final position = tester.state<ScrollableState>(scrollable).position;
  final mapRect = tester.getRect(map);
  final cargo = find.byKey(const Key('mine-site-cargo'));
  final sell = find.byKey(const Key('mine-site-sell'));
  var clearTop = mapRect.top + 8;
  if (tester.any(cargo)) {
    clearTop = math.max(clearTop, tester.getRect(cargo).bottom + 8);
  }
  final back = find.byKey(const Key('mine-site-back'));
  if (tester.any(back)) {
    clearTop = math.max(clearTop, tester.getRect(back).bottom + 8);
  }
  var clearBottom = mapRect.bottom - 12;
  if (tester.any(sell)) {
    clearBottom = math.min(clearBottom, tester.getRect(sell).top - 2);
  }

  Rect cellRect() {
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
    final rect = cellRect();
    if (rect.top < clearTop) {
      position.jumpTo(position.pixels - (clearTop - rect.top));
    } else if (rect.bottom > clearBottom) {
      position.jumpTo(position.pixels + (rect.bottom - clearBottom));
    } else {
      break;
    }
    await tester.pump();
  }

  final railFinder = find.byKey(const Key('mining-depth-rail'));
  final rail = tester.any(railFinder) ? tester.getRect(railFinder) : Rect.zero;
  final rect = cellRect();
  final candidates = <Offset>[
    rect.center,
    Offset(rect.center.dx, rect.bottom - 4),
    Offset(rect.left + 6, rect.center.dy),
    Offset(rect.right - 6, rect.bottom - 4),
    Offset(rect.center.dx, rect.top + 4),
  ];
  return candidates.firstWhere(
    (candidate) =>
        mapRect.contains(candidate) &&
        !rail.contains(candidate) &&
        candidate.dy > clearTop &&
        candidate.dy <= clearBottom,
    orElse: () =>
        throw TestFailure('no clear point for $cell in ${rect.toString()}'),
  );
}

String _moveActionLabel(MiningDepositDefinition deposit) {
  final site = MiningContentRegistry.stellarMining().site(
    MiningSiteId.landingBasin,
  );
  final band = bandForDeposit(deposit);
  final siblings = site.deposits
      .where((other) => other.size == deposit.size)
      .toList(growable: false);
  if (siblings.length == 1) return 'Move to ${band.label}';
  return 'Move to ${band.label} ${siblings.indexOf(deposit) + 1}';
}

/// Commissioned Landing Basin with the given placed rigs and cargo.
MiningSave _landingRigsState(
  List<MiningRigPlacement> rigs, {
  double cargo = 0,
}) {
  final base = deployedLandingState(_start, cargo: cargo);
  return base.copyWith(
    sites: {
      ...base.sites,
      MiningSiteId.landingBasin: base.sites[MiningSiteId.landingBasin]!
          .copyWith(rigPlacements: rigs),
    },
  );
}

MiningGridPainter _gridPainter(WidgetTester tester) =>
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

MiningSave _dragTierState() {
  final base = deployedLandingState(_start);
  return base.copyWith(
    docks: {
      ...base.docks,
      MiningPlanetId.homeworld: {
        ...base.docks[MiningPlanetId.homeworld]!,
        DockBayId.b1: RigTier.t2,
      },
    },
    sites: {
      ...base.sites,
      MiningSiteId.landingBasin: base.sites[MiningSiteId.landingBasin]!
          .copyWith(
            rigPlacements: [
              MiningRigPlacement(tier: RigTier.t2, cell: landingRigCell),
            ],
          ),
    },
  );
}

/// A commissioned Landing Basin rig with cargo exactly below the 900-unit
/// pocket capacity, so two 0.25/s tick-seconds cross it.
MiningSave _dragCargoState(MiningGridCell rigCell) {
  final base = deployedLandingState(_start);
  return base.copyWith(
    sites: {
      ...base.sites,
      MiningSiteId.landingBasin: base.sites[MiningSiteId.landingBasin]!
          .copyWith(
            storedAmount: 899.75,
            rigPlacements: [
              MiningRigPlacement(tier: RigTier.t1, cell: rigCell),
            ],
          ),
    },
  );
}

MineSiteScreen _dragMineSite(WidgetTester tester) =>
    tester.widget<MineSiteScreen>(find.byType(MineSiteScreen));

MineSiteScreenState _dragScreenState(WidgetTester tester) =>
    tester.state<MineSiteScreenState>(find.byType(MineSiteScreen));

MiningRigDragSource _dragDockSource(
  WidgetTester tester, {
  DockBayId bay = DockBayId.b1,
  int pointer = 1,
  Object? session,
}) {
  final screen = _dragMineSite(tester);
  return MiningRigDragSource(
    session: session ?? Object(),
    pointer: pointer,
    tier: screen.fleetDock.bay(bay).rig!,
    siteId: screen.view.siteId,
    planetId: screen.view.planetId,
    bayId: bay,
  );
}

MiningRigDragSource _dragPlacedSource(
  WidgetTester tester,
  MiningGridCell cell, {
  int pointer = 2,
  Object? session,
}) {
  final screen = _dragMineSite(tester);
  return MiningRigDragSource(
    session: session ?? Object(),
    pointer: pointer,
    tier: screen.view.rigAt(cell)!.placement.tier,
    siteId: screen.view.siteId,
    planetId: screen.view.planetId,
    cell: cell,
  );
}

Future<void> _enterLanding(WidgetTester tester) async {
  final enter = find.byKey(const Key('site-card-landingBasin-enter'));
  await tester.ensureVisible(enter);
  await tester.pump();
  await tester.tap(enter);
  await tester.pump();
}

Future<void> _selectBay(WidgetTester tester, DockBayId bay) async {
  await tester.tap(find.byKey(ValueKey<String>(bay.name)));
  await tester.pump();
}

Future<void> _dragBegin(WidgetTester tester, MiningRigDragSource source) async {
  expect(
    _dragMineSite(tester).onDragStart!(source),
    isTrue,
    reason: 'a valid source should claim the drag',
  );
  await tester.pump();
}

Future<void> _dragDropCell(
  WidgetTester tester,
  MiningRigDragSource source,
  MiningGridCell cell,
) async {
  _dragMineSite(tester).onGridDrop!(source, cell);
  await tester.binding.idle();
  await tester.pump(const Duration(milliseconds: 300));
}

Future<void> _dragDropBay(
  WidgetTester tester,
  MiningRigDragSource source,
  DockBayId bay,
) async {
  _dragMineSite(tester).onBayDrop!(source, bay);
  await tester.binding.idle();
  await tester.pump(const Duration(milliseconds: 300));
}
