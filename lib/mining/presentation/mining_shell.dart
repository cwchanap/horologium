import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:horologium/game/audio_manager.dart';
import 'package:horologium/game/storage_alerts.dart';
import 'package:horologium/mining/fleet_dock_view.dart';
import 'package:horologium/mining/mine_site_view.dart';
import 'package:horologium/mining/mining_content.dart';
import 'package:horologium/mining/mining_controller.dart';
import 'package:horologium/mining/mining_grid.dart';
import 'package:horologium/mining/mining_progression_views.dart';
import 'package:horologium/mining/mining_save_repository.dart';
import 'package:horologium/mining/mining_simulation.dart';
import 'package:horologium/mining/mining_state.dart';
import 'package:horologium/mining/mining_stockpile.dart';
import 'package:horologium/mining/next_goal_view.dart';
import 'package:horologium/mining/presentation/mining_drag.dart';
import 'package:horologium/mining/presentation/mining_grid_map.dart';
import 'package:horologium/mining/presentation/mining_merge_reward.dart';
import 'package:horologium/mining/presentation/mining_navigation.dart';
import 'package:horologium/mining/presentation/mining_sheet_frame.dart';
import 'package:horologium/mining/presentation/mining_settings_sheet.dart';
import 'package:horologium/mining/presentation/mining_theme.dart';
import 'package:horologium/mining/presentation/mining_visuals.dart';
import 'package:horologium/mining/presentation/mine_site_screen.dart';
import 'package:horologium/mining/presentation/offline_return_sheet.dart';
import 'package:horologium/mining/presentation/planet_mastered_card.dart';
import 'package:horologium/mining/presentation/relaunch_sheet.dart';
import 'package:horologium/mining/presentation/site_deck_screen.dart';
import 'package:horologium/mining/presentation/star_map_screen.dart';
import 'package:horologium/mining/presentation/stockpile_sheet.dart';
import 'package:horologium/mining/presentation/technology_sheet.dart';
import 'package:horologium/mining/presentation/world_map_screen.dart';
import 'package:horologium/mining/star_map_view.dart';
import 'package:horologium/mining/site_deck_view.dart';
import 'package:horologium/mining/world_map_layout.dart';

/// Which home surface a body with a map opens on and the header toggle
/// switches between. Transient shell state only — it is never persisted.
enum MiningHomeView { map, sites }

class MiningShell extends StatefulWidget {
  const MiningShell({
    super.key,
    this.content,
    this.repository,
    this.nowUtc,
    this.audioManager,
    this.storageAlerts,
    this.initialHomeView = MiningHomeView.map,
  });

  final MiningContentRegistry? content;
  final MiningSaveRepository? repository;
  final DateTime Function()? nowUtc;
  final AudioManager? audioManager;
  final StorageAlerts? storageAlerts;

  /// The home view a body with a map opens on. Tests start on [sites] so the
  /// Site Deck paths they exercise stay unchanged; production keeps the
  /// default [map].
  final MiningHomeView initialHomeView;

  /// The result panel's authored message style. The rendered Text is pinned
  /// to it with a [DefaultTextStyle], so panel geometry never inherits the
  /// ambient Material text style (its line height and letter spacing differ
  /// per platform typography and silently change wrapping).
  static const _messageStyle = TextStyle(
    fontFamily: 'Orbitron',
    fontFamilyFallback: ['IBM Plex Mono'],
    fontSize: 13,
    fontWeight: FontWeight.w600,
    color: MiningTheme.primaryText,
  );

  /// The panel's frame, shared by the rendered Container and the clearance
  /// measurement so its text inset cannot drift from its padding and border.
  static const _panelPadding = EdgeInsets.symmetric(
    horizontal: 16,
    vertical: 14,
  );
  static const _panelBorderWidth = 1.0;

  static double get _panelHorizontalChrome =>
      _panelPadding.horizontal + 2 * _panelBorderWidth;

  static double get _panelVerticalChrome =>
      _panelPadding.vertical + 2 * _panelBorderWidth;

  static TextPainter _messagePainter(
    String message, {
    required double panelWidth,
    TextScaler textScaler = TextScaler.noScaling,
    bool boldText = false,
  }) => TextPainter(
    text: TextSpan(
      text: message,
      style: boldText
          ? _messageStyle.merge(const TextStyle(fontWeight: FontWeight.bold))
          : _messageStyle,
    ),
    textDirection: TextDirection.ltr,
    textScaler: textScaler,
  )..layout(maxWidth: math.max(0, panelWidth - _panelHorizontalChrome));

  /// Measures [message] wrapped at [panelWidth] with production font
  /// metrics, so the landscape clearance decision uses the same text layout
  /// the panel renders. [panelWidth] is the frame width; the Text's inset is
  /// the frame padding plus a 1px border per side, and is clamped to
  /// non-negative so very small usable widths cannot drive negative
  /// TextPainter constraints. [boldText] mirrors the framework's bold-text
  /// accessibility merge on the rendered Text (w600 → w700 changes wrapping).
  @visibleForTesting
  static double measureMessageHeight(
    String message, {
    required double panelWidth,
    TextScaler textScaler = TextScaler.noScaling,
    bool boldText = false,
  }) {
    final painter = _messagePainter(
      message,
      panelWidth: panelWidth,
      textScaler: textScaler,
      boldText: boldText,
    );
    final height = painter.height;
    painter.dispose();
    return height;
  }

  /// One rendered line's height with the panel's text style, used to cap the
  /// visible lines when the panel is shorter than the message.
  static double _messageLineHeight(
    String message, {
    required double panelWidth,
    TextScaler textScaler = TextScaler.noScaling,
    bool boldText = false,
  }) {
    final painter = _messagePainter(
      message,
      panelWidth: panelWidth,
      textScaler: textScaler,
      boldText: boldText,
    );
    final lineHeight = painter.preferredLineHeight;
    painter.dispose();
    return lineHeight;
  }

  @override
  State<MiningShell> createState() => _MiningShellState();
}

/// Read-only identity handles into the mounted [MiningShell] state.
abstract class MiningShellHandles implements State<MiningShell> {
  MiningController get controller;
  AudioManager get audioManager;
  bool get reducedMotion;
  void openSettings();
  void openTechnology({TechnologyTrack? initialTrack});
  void openStockpile();
}

class _MiningShellState extends State<MiningShell>
    with WidgetsBindingObserver
    implements MiningShellHandles {
  /// The most recently created shell owns the single pending storage
  /// alert. The lease is checked both when a projection is requested and
  /// again when the queued write runs ([StorageAlerts.ownsAlert]), so a
  /// superseded shell's stale work drops while its surviving in-flight
  /// writes stay ordered ahead of the newest owner's on the shared write
  /// chain.
  static _MiningShellState? _alertOwner;

  late final MiningContentRegistry _content;
  late final MiningController _controller;
  late final AudioManager _audioManager;
  late final bool _createdAudioManager;
  late final StorageAlerts _storageAlerts;
  late MiningSave _displayState;
  late final _MiningDisplayNotifier _displayNotifier;
  late final DateTime Function() _nowUtc;
  Timer? _refreshTimer;
  String? _message;

  /// Gold styling for the first-commissioning message; every other message is
  /// the standard cyan panel.
  bool _messageMilestone = false;

  /// What a milestone message's panel keeps clear of, measured once when the
  /// message shows so a later scroll or refresh never moves the panel.
  _MessageAvoid? _messageAvoid;
  int _messageSequence = 0;
  Timer? _messageTimer;

  /// Names the Mine Site map's scene surface, so a placed cell's on-screen
  /// rect can be measured without the shell knowing the scroll or scale.
  final GlobalKey _gridSurfaceKey = GlobalKey();

  /// The one transient merge/upgrade reward, replaced per confirmed save and
  /// cleared with the surface that showed it. Never persisted.
  MiningMergeReward? _mergeReward;
  int _mergeRewardSequence = 0;
  Timer? _mergeRewardTimer;

  /// Bumped whenever the visible surface changes. A merge/upgrade resolving
  /// after its initiating surface is gone must stay silent and reward-free.
  int _surfaceEpoch = 0;
  bool _initialized = false;
  bool _initializationFailed = false;
  // Set by the first paused/hidden event and cleared on resume: the only
  // reliable record that the app truly left the foreground, since a real
  // device also emits inactive on its way back to resumed.
  bool _backgrounded = false;
  bool _reducedMotion = false;
  bool _recoverySnackBarScheduled = false;
  DockBayId? _selectedBay;

  /// True while [_selectedBayId] is the rig a spawn just placed, so the next
  /// tap on another dock rig selects it instead of merging by accident. Any
  /// other selection change clears it; a drag from the bay still merges.
  bool _selectionFromSpawn = false;
  DockBayId? get _selectedBayId => _selectedBay;
  set _selectedBayId(DockBayId? bay) {
    _selectedBay = bay;
    _selectionFromSpawn = false;
  }

  /// The single transient drag session, beside the tap selection it projects
  /// over. Null whenever no drag is committed.
  MiningRigDragSource? _dragSource;

  /// Set by the shell Listener when the owning pointer goes up, so an
  /// outside-target completion can reject once without trusting framework
  /// acceptance alone. A cancel clears the source instead.
  bool _dragPointerReleased = false;

  /// The session whose root-overlay ghost may draw. A forced cancellation
  /// clears this before the source pointer lifts, so navigation never leaves
  /// a ghost over the next surface.
  final ValueNotifier<Object?> _visibleDragSession = ValueNotifier<Object?>(
    null,
  );

  MiningSiteId? _openSiteId;
  int _miningImpactSequence = 0;

  /// Background invalidation marker for transient strikes/beats. Bumped once
  /// per foreground→background transition; it is not a production sequence.
  int _impactEpoch = 0;

  /// Incremented for every lifecycle event so an awaited resume can prove no
  /// later hide/inactive event superseded it.
  int _lifecycleEpoch = 0;

  /// Accrued while stale resumes completed in the background; merged into the
  /// next genuine foreground resume so no away report is dropped.
  OfflineProductionSummary? _deferredReturnSummary;

  /// Scene sheets currently covering the primary surface. A deck behind any
  /// of them skips time-to-full projections until the last cover closes.
  int _sceneSheetDepth = 0;
  MiningNavigationDestination _selectedDestination =
      MiningNavigationDestination.siteDeck;

  /// The home view under the site-deck destination for a body with a map:
  /// the world map by default, swapped only by the header toggle and kept
  /// for the shell's life. A body without a map always shows the Site Deck.
  late MiningHomeView _homeView;

  /// The site last entered on the active body; the map reopens centred on
  /// it and falls back to the body's first site when null. Cleared when the
  /// active body changes and after a successful Relaunch.
  MiningSiteId? _lastEnteredSiteId;

  @override
  void initState() {
    super.initState();
    _homeView = widget.initialHomeView;
    _createdAudioManager = widget.audioManager == null;
    _audioManager = widget.audioManager ?? AudioManager();
    _storageAlerts = widget.storageAlerts ?? StorageAlerts();
    _content = widget.content ?? MiningContentRegistry.stellarMining();
    final nowUtc = widget.nowUtc ?? () => DateTime.now().toUtc();
    _nowUtc = nowUtc;
    _controller = MiningController(
      content: _content,
      repository: widget.repository ?? MiningSaveRepository(content: _content),
      nowUtc: nowUtc,
    );
    _displayState = MiningSave.initial(nowUtc: nowUtc());
    _displayNotifier = _MiningDisplayNotifier(_displayState);
    WidgetsBinding.instance.addObserver(this);
    _alertOwner = this;
    _storageAlerts.ownsAlert = () => identical(_alertOwner, this);
    unawaited(_initialize());
  }

  Future<void> _initialize() async {
    try {
      await _audioManager.loadPrefs();
      await _storageAlerts.loadPrefs();
      await _controller.initialize();
    } catch (error, stackTrace) {
      if (kDebugMode) {
        debugPrint('Mining initialization failed: $error\n$stackTrace');
      }
      if (mounted) setState(() => _initializationFailed = true);
      return;
    }
    final pendingReturnSummary = _controller.takePendingReturnSummary();
    if (!mounted) return;
    // Any pending alert from a previous run is stale now: the player is in
    // the foreground, and the next background transition re-projects from
    // the loaded state. Only the owner clears it: a superseded shell
    // finishing its load late must not cancel the alert the newer shell
    // already armed.
    if (identical(_alertOwner, this)) unawaited(_storageAlerts.cancel());
    _initialized = true;
    unawaited(_audioManager.playSound(GameSound.tap));
    _refreshPresentation(announceCargo: false);
    _scheduleRecoverySnackBar();
    // Initialization may have finished while the app is already in the
    // background: the pause event was ignored until _initialized flipped,
    // so the paused path never checkpointed or replaced the stale alert
    // just cancelled above. Run that checkpoint/projection here instead of
    // waiting for a backgrounded event that cannot come; _backgrounded
    // stays false so resume still treats this as a silent return.
    if (_isBackgrounded()) {
      unawaited(_checkpoint().whenComplete(_scheduleStorageAlert));
    } else {
      _startRefreshTimer();
    }
    if (pendingReturnSummary != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_showOfflineReturn(pendingReturnSummary));
      });
    }
  }

  void _retryInitialization() {
    setState(() => _initializationFailed = false);
    unawaited(_initialize());
  }

  void _startRefreshTimer() {
    _refreshTimer?.cancel();
    _refreshTimer = Timer.periodic(
      const Duration(seconds: 1),
      (_) => _refreshForegroundProduction(),
    );
  }

  void _refreshForegroundProduction() {
    if (_controller.isBusy || _isBackgrounded()) return;

    final before = _controller.state;

    _controller.refresh();

    final openSiteId = _openSiteId;
    if (openSiteId != null &&
        MiningVisuals.depositFramesFor(openSiteId) != null) {
      final site = _controller.state.sites[openSiteId]!;
      if (site.rigPlacements.isNotEmpty &&
          site.storedAmount > before.sites[openSiteId]!.storedAmount) {
        _miningImpactSequence++;
      }
    }

    _refreshPresentation();
  }

  void _announceFullCargo(MiningSave before) {
    if (before.activePlanetId != _controller.state.activePlanetId) return;
    for (final site in _content.planet(before.activePlanetId).sites) {
      final progress = _controller.state.sites[site.id]!;
      // The one weighted capacity also covers uncommissioned staffed sites.
      final capacity = SiteMetrics.of(
        content: _content,
        site: site,
        progress: progress,
        technology: _controller.state.technology,
      ).capacity;
      if (capacity > 0 &&
          before.sites[site.id]!.storedAmount < capacity &&
          progress.storedAmount >= capacity) {
        unawaited(_audioManager.playSound(GameSound.cargoFull));
        break;
      }
    }
  }

  /// Plays the strike cue only for the epoch that is still current. A ticker
  /// can reach contact before the child receives the new epoch; the closure
  /// captured by the old build then carries an older epoch and is rejected.
  void _playMiningImpact(int epoch) {
    if (epoch != _impactEpoch || _isBackgrounded()) return;
    final openSiteId = _openSiteId;
    if (mounted &&
        openSiteId != null &&
        MiningVisuals.depositFramesFor(openSiteId) != null &&
        (ModalRoute.of(context)?.isCurrent ?? false)) {
      unawaited(_audioManager.playSound(GameSound.mining));
    }
  }

  @override
  MiningController get controller => _controller;

  @override
  AudioManager get audioManager => _audioManager;

  @override
  bool get reducedMotion => _reducedMotion;

  void _refreshPresentation({bool announceCargo = true}) {
    if (!_initialized) return;
    if (announceCargo) _announceFullCargo(_displayState);
    _displayState = _controller.state;
    // The published save is the drag's source of truth: when the bay, tier, or
    // placement it captured is gone, the session can never dispatch again.
    final drag = _dragSource;
    if (drag != null && !_rigDragSourceIsLive(drag)) {
      _cancelRigDrag(notify: false);
    }
    _displayNotifier.refresh(_controller.state);
    _reducedMotion =
        MediaQuery.maybeOf(context)?.disableAnimations ?? _reducedMotion;
    if (mounted) setState(() {});
  }

  void _scheduleRecoverySnackBar() {
    if (!_controller.recoveredFromInvalidSave || _recoverySnackBarScheduled) {
      return;
    }
    _recoverySnackBarScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _showResult(
        'Mining progress could not be loaded, so a fresh mining save was '
        'started.',
      );
    });
  }

  Future<void> _showOfflineReturn(OfflineProductionSummary summary) {
    // A return that produced nothing is still worth a sheet when a site needs
    // the player: every rig may have idled on a dry mine before they left.
    if (summary.elapsedAway < const Duration(minutes: 5) ||
        (summary.totalProduced <= 0 &&
            !OfflineReturnSheet.needsAttention(
              summary: summary,
              content: _content,
              state: _displayState,
            ))) {
      return Future<void>.value();
    }
    return _showModalSheet(
      OfflineReturnSheet(
        summary: summary,
        content: _content,
        state: _displayState,
        liveState: _displayNotifier,
        onSellCargo: _sellCargo,
      ),
    );
  }

  Future<void> _showModalSheet(Widget child) async {
    _cancelRigDrag();
    final route = ModalRoute.of(context);
    // A popped shell can stay mounted through its exit animation. It must not
    // push a sheet over the menu that already replaced it; a covering sheet
    // above this route leaves it active, so isActive (not isCurrent) is right.
    if (route == null || !route.isActive) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black26,
      constraints: const BoxConstraints(maxWidth: double.infinity),
      sheetAnimationStyle: _reducedMotion ? AnimationStyle.noAnimation : null,
      builder: (_) => child,
    );
    if (mounted) unawaited(_audioManager.playSound(GameSound.tap));
  }

  /// The floating mastery card is presented as a dialog rather than a bottom
  /// sheet. A bottom sheet's Material spans the viewport width inside its band
  /// and would swallow taps beside the card. The dialog keeps only the
  /// composition-sized child interactive, so every outside tap above or beside
  /// it reaches the dismissible barrier. The card itself centers roomy portrait
  /// content above a HUD-safe floor and bottom-anchors compact layouts.
  Future<void> _showMasteryCardBuilder(WidgetBuilder builder) async {
    _cancelRigDrag();
    await showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
      barrierColor: Colors.black26,
      useRootNavigator: false,
      transitionDuration: _reducedMotion
          ? Duration.zero
          : const Duration(milliseconds: 220),
      pageBuilder: (context, _, _) => builder(context),
      transitionBuilder: (context, animation, _, child) {
        if (_reducedMotion) return child;
        return SlideTransition(
          position: Tween<Offset>(begin: const Offset(0, 1), end: Offset.zero)
              .animate(
                CurvedAnimation(
                  parent: animation,
                  curve: Curves.easeOutCubic,
                  reverseCurve: Curves.easeInCubic,
                ),
              ),
          child: child,
        );
      },
    );
    if (mounted) unawaited(_audioManager.playSound(GameSound.tap));
  }

  Future<void> _showMiningSceneSheet({
    required MiningNavigationDestination destination,
    required Widget Function(BuildContext context, MiningSave state) builder,
  }) async {
    final settings = destination == MiningNavigationDestination.settings;
    final site = _content.site(
      _openSiteId ??
          _content.planet(_displayState.activePlanetId).sites.first.id,
    );

    ModalRoute<void>? sheetRoute;
    _sceneSheetDepth++;
    try {
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        backgroundColor: Colors.transparent,
        barrierColor: Colors.black26,
        constraints: const BoxConstraints(maxWidth: double.infinity),
        sheetAnimationStyle: _reducedMotion ? AnimationStyle.noAnimation : null,
        builder: (sheetContext) {
          sheetRoute ??= ModalRoute.of<void>(sheetContext);
          return ValueListenableBuilder<MiningSave>(
            valueListenable: _displayNotifier,
            builder: (context, state, _) {
              final totals = activePlanetTotals(_content, state);
              return MiningSheetScene(
                backgroundAsset: settings ? site.cardAsset : site.cavernAsset,
                destination: destination,
                cash: state.cash,
                cargo: totals.cargo,
                capacity: totals.capacity,
                projectedValue: totals.projectedValue,
                onDestinationSelected: (next) {
                  if (next == destination) return;
                  Navigator.of(sheetContext).pop();
                  _handleNavigation(next);
                },
                child: builder(context, state),
              );
            },
          );
        },
      );
      // The pushed future resolves when the route is popped, before its exit
      // animation starts. Keep the cover counted until the transition (and
      // overlay removal) has finished, so the deck cannot forecast on the
      // first exit frame while the sheet still covers it.
      await sheetRoute?.completed;
    } finally {
      _sceneSheetDepth--;
      if (mounted) setState(() {});
    }
    if (mounted) unawaited(_audioManager.playSound(GameSound.tap));
  }

  @override
  void openSettings() {
    if (!_initialized) return;
    _cancelRigDrag();
    // The sheet covers the site without changing _openSiteId, so it is its
    // own surface change for any in-flight merge reward.
    _surfaceEpoch++;
    _clearMergeReward();
    unawaited(_audioManager.playSound(GameSound.tap));
    unawaited(_audioManager.maybeStartBgm());
    final settingsSheet = MiningSettingsSheet(
      audioManager: _audioManager,
      storageAlerts: _storageAlerts,
    );
    unawaited(
      _showMiningSceneSheet(
        destination: MiningNavigationDestination.settings,
        builder: (context, _) => settingsSheet,
      ),
    );
  }

  @override
  void openTechnology({TechnologyTrack? initialTrack}) {
    if (!_initialized) return;
    _cancelRigDrag();
    // See openSettings: the covering sheet invalidates an in-flight reward.
    _surfaceEpoch++;
    _clearMergeReward();
    unawaited(_audioManager.playSound(GameSound.tap));
    unawaited(_audioManager.maybeStartBgm());
    unawaited(
      _showMiningSceneSheet(
        destination: MiningNavigationDestination.technology,
        builder: (context, state) => TechnologySheet(
          view: TechnologySheetView.from(
            state: state,
            content: _content,
            isBusy: _controller.isBusy,
          ),
          initialTrack: initialTrack,
          onPurchase: (track) => _purchaseTechnology(
            track,
            initiatingRoute: ModalRoute.of(context),
          ),
          onSelectionChanged: () =>
              unawaited(_audioManager.playSound(GameSound.tap)),
        ),
      ),
    );
  }

  @override
  void openStockpile() {
    if (!_initialized) return;
    _cancelRigDrag();
    // See openSettings: the covering sheet invalidates an in-flight reward.
    _surfaceEpoch++;
    _clearMergeReward();
    unawaited(_audioManager.playSound(GameSound.tap));
    unawaited(_audioManager.maybeStartBgm());
    unawaited(
      _showMiningSceneSheet(
        destination: MiningNavigationDestination.stockpile,
        builder: (context, state) => StockpileSheet(
          view: StockpileSheetView.from(
            state: state,
            content: _content,
            isBusy: _controller.isBusy,
          ),
          content: _content,
          onSell: () => _sellCargo(initiatingRoute: ModalRoute.of(context)),
          onSetKeep: (resource, keep) {
            _runSheetAction(
              () => _controller.setKeepThreshold(resource, keep),
              successMessage: null,
              sound: GameSound.tap,
              initiatingRoute: ModalRoute.of(context),
            );
          },
        ),
      ),
    );
  }

  void _purchaseTechnology(
    TechnologyTrack track, {
    ModalRoute<dynamic>? initiatingRoute,
  }) {
    _runSheetAction(
      () => _controller.purchaseTechnology(track),
      successMessage: null,
      sound: GameSound.upgrade,
      initiatingRoute: initiatingRoute,
    );
  }

  void _surveyPlanet(MiningPlanetId id) {
    _runSheetAction(
      () => _controller.surveyPlanet(id),
      successMessage: '${_content.planet(id).name} surveyed.',
      sound: GameSound.upgrade,
    );
  }

  void _unlockPlanet(MiningPlanetId id) {
    _runSheetAction(
      () => _controller.unlockPlanet(id),
      successMessage: '${_content.planet(id).name} unlocked.',
      sound: GameSound.milestone,
    );
  }

  void _travelToPlanet(MiningPlanetId id) {
    _runSheetAction(
      () => _controller.switchPlanet(id),
      successMessage: 'Traveled to ${_content.planet(id).name}.',
      sound: GameSound.travel,
    );
  }

  /// Relays the next frontier's already-projected Star map gates so the
  /// card never recalculates mastery, surveying, or cash itself.
  Future<void> _showPlanetMastered(MiningPlanetId planetId) {
    final planet = _content.planet(planetId);
    final isFinal = planetId == _content.finalPlanetId;
    // One projection for every planet, including the final one, so the card
    // never recalculates gates or the next-run multiplier itself.
    final mapView = StarMapView.from(
      state: _controller.state,
      content: _content,
    );
    final successorId = isFinal
        ? null
        : MiningPlanetId.values[planetId.index + 1];
    final successorView = successorId == null
        ? null
        : mapView.body(successorId);
    return _showMasteryCardBuilder(
      (context) => PlanetMasteredCard(
        masteredPlanet: planet,
        isFinal: isFinal,
        successorName: successorView?.name,
        requirements: successorView?.requirements ?? const [],
        nextSaleMultiplier: mapView.nextSaleMultiplier,
        rewardCash: planet.masteryRewardCash,
        onContinue: () => Navigator.of(context).pop(),
        onOpenMap: () {
          // Mastery can land while a Technology/Settings sheet opened during
          // the pending save sits under this card; unwind every covering
          // sheet so the map is not left behind one.
          Navigator.of(context).popUntil((route) => route is! PopupRoute);
          _handleNavigation(MiningNavigationDestination.starMap);
        },
        onRelaunch: () {
          Navigator.of(context).popUntil((route) => route is! PopupRoute);
          _openRelaunchSheet();
        },
      ),
    );
  }

  void _openRelaunchSheet() {
    if (!_initialized) return;
    _cancelRigDrag();
    unawaited(_audioManager.playSound(GameSound.tap));
    unawaited(
      _showModalSheet(
        RelaunchSheet(
          relaunchCount: _controller.state.relaunchCount,
          onConfirm: _confirmRelaunch,
        ),
      ),
    );
  }

  /// Sheet confirm handler. The sheet dismisses itself first; only a
  /// successful relaunch (counter increase) navigates back to the deck.
  /// A queued mutation would make _runSheetAction return silently, so the
  /// busy case reports the wait here instead.
  Future<void> _confirmRelaunch() async {
    if (!_initialized) return;
    if (_controller.isBusy) {
      unawaited(_audioManager.playSound(GameSound.reject));
      _showResult('Finishing previous action…');
      return;
    }
    final before = _controller.state.relaunchCount;
    await _runSheetAction(
      _controller.relaunch,
      successMessage: 'Relaunch complete.',
      sound: GameSound.milestone,
    );
    if (!mounted || _controller.state.relaunchCount <= before) return;
    // The fresh run starts on the body's first site, not the one the
    // previous run last entered.
    _lastEnteredSiteId = null;
    _showPrimarySurface(MiningNavigationDestination.siteDeck);
  }

  void _surveySite(MiningSiteId id) {
    _runSheetAction(
      () => _controller.surveySite(id),
      successMessage: 'Site surveyed.',
      sound: GameSound.upgrade,
    );
  }

  void _buildSite(MiningSiteId id) {
    _runSheetAction(
      () => _controller.buildSite(id),
      successMessage: 'Site built.',
      sound: GameSound.upgrade,
    );
  }

  void _spawnRig() => _spawnRigTier(null);

  /// Claims the one drag session synchronously. A competing or stale source
  /// gets false and can neither clear nor dispatch for the current owner.
  bool _beginRigDrag(MiningRigDragSource source) {
    if (!_initialized || _controller.isBusy || _dragSource != null) {
      return false;
    }
    final state = _controller.state;
    if (source.siteId != _openSiteId ||
        source.planetId != state.activePlanetId) {
      return false;
    }
    if (source.isDockSource) {
      final dock = state.docks[source.planetId];
      if (dock == null || dock[source.bayId] != source.tier) return false;
    } else {
      final site = state.sites[source.siteId];
      if (site == null ||
          !site.rigPlacements.any(
            (placement) =>
                placement.cell == source.cell && placement.tier == source.tier,
          )) {
        return false;
      }
    }
    _visibleDragSession.value = source.session;
    setState(() {
      _dragSource = source;
      _dragPointerReleased = false;
    });
    return true;
  }

  /// Drops the session without feedback: release/cleanup paths only.
  void _clearRigDrag({bool notify = true}) {
    if (_dragSource == null && !_dragPointerReleased) return;
    if (notify && mounted) {
      setState(() {
        _dragSource = null;
        _dragPointerReleased = false;
      });
    } else {
      _dragSource = null;
      _dragPointerReleased = false;
    }
  }

  /// Forced cancellation, distinct from a drop's [_consumeRigDrag]: the owner
  /// goes away and the matching root-overlay avatar is hidden here, so a
  /// surface change cannot leave it until the original pointer lifts.
  void _cancelRigDrag({bool notify = true}) {
    _visibleDragSession.value = null;
    _clearRigDrag(notify: notify);
  }

  void _handleShellPointerUp(PointerUpEvent event) {
    final drag = _dragSource;
    if (drag == null || drag.pointer != event.pointer) return;
    _dragPointerReleased = true;
    // A source unmounted across the orientation breakpoint never delivers its
    // Draggable completion, so nothing consumes the session. Drop targets and
    // onDragEnd run later in this same pointer dispatch; settle what remains
    // after them instead of stranding every site action.
    // The pointer genuinely lifted outside every target, so it rejects once
    // like any other outside release; a source that is no longer live (or a
    // route that has been popped) still ends silently through the finalizer.
    scheduleMicrotask(() {
      final current = _dragSource;
      if (!mounted || current == null || !_dragPointerReleased) return;
      if (current.pointer != event.pointer) return;
      _finalizeRigDrag(
        current,
        () => _rejectRigDrop('Drop on a highlighted target.'),
      );
    });
  }

  /// A system cancel of the owning pointer is silent. An unrelated finger's
  /// cancel must not clear or reject the current session.
  void _handleShellPointerCancel(PointerCancelEvent event) {
    final drag = _dragSource;
    if (drag != null && drag.pointer == event.pointer) _cancelRigDrag();
  }

  /// The synchronous owner for a payload's per-gesture token: the shell field,
  /// not the last painted widget props, so a no-pump cross-surface drop
  /// dispatches.
  MiningRigDragSource? _resolveRigDragToken(Object session) {
    final drag = _dragSource;
    return drag != null && identical(drag.session, session) ? drag : null;
  }

  /// Takes the matching session away from the shell before any shared action
  /// runs, so normal tap guards cannot block it and late callbacks no-op.
  bool _consumeRigDrag(MiningRigDragSource source) {
    final drag = _dragSource;
    if (drag == null || !drag.sameSession(source)) return false;
    _clearRigDrag();
    return true;
  }

  /// Rechecks the captured source against freshly accrued state at release.
  bool _rigDragSourceIsLive(MiningRigDragSource source) {
    final state = _controller.state;
    if (source.siteId != _openSiteId ||
        source.planetId != state.activePlanetId) {
      return false;
    }
    if (source.isDockSource) {
      return state.docks[source.planetId]?[source.bayId] == source.tier;
    }
    final site = state.sites[source.siteId];
    return site != null &&
        site.rigPlacements.any(
          (placement) =>
              placement.cell == source.cell && placement.tier == source.tier,
        );
  }

  void _rejectRigDrop(String message) {
    unawaited(_audioManager.playSound(GameSound.reject));
    _showResult(message);
  }

  /// The one completion path for every drag. The matching session is consumed
  /// first. A source the latest save no longer matches is dropped silently
  /// before the busy check, so an out-of-band mutation that consumed it cannot
  /// also play the unrelated busy rejection.
  void _finalizeRigDrag(MiningRigDragSource source, VoidCallback action) {
    if (!_consumeRigDrag(source) || !_initialized) return;
    // A popped shell stays mounted through its exit animation; a drop that
    // lands in that window must not mutate or save behind the menu.
    if (ModalRoute.of(context)?.isActive == false) return;
    if (!_rigDragSourceIsLive(source)) return;
    if (_controller.isBusy) {
      _rejectRigDrop('Finishing previous action…');
      return;
    }
    action();
  }

  void _dispatchRigGridDrop(MiningRigDragSource source, MiningGridCell cell) {
    _finalizeRigDrag(
      source,
      () => _handleSiteGridCellTap(
        cell,
        sourceBay: source.bayId,
        moveFrom: source.cell,
      ),
    );
  }

  void _dispatchRigBayDrop(MiningRigDragSource source, DockBayId bayId) {
    _finalizeRigDrag(source, () => _handleDockBayTap(bayId, source: source));
  }

  /// Outside both drop targets. Only a matching live session's genuine
  /// pointer-up rejects; a system cancel or stale completion stays silent.
  void _endRigDrag(MiningRigDragSource source) {
    final drag = _dragSource;
    if (drag == null || !drag.sameSession(source)) return;
    if (_dragPointerReleased) {
      _finalizeRigDrag(
        source,
        () => _rejectRigDrop('Drop on a highlighted target.'),
      );
      return;
    }
    // The framework completion and the shell Listener share one pointer
    // event; let that dispatch finish before deciding cancellation.
    scheduleMicrotask(() {
      final current = _dragSource;
      if (!mounted || current == null || !current.sameSession(source)) return;
      if (_dragPointerReleased) {
        _finalizeRigDrag(
          source,
          () => _rejectRigDrop('Drop on a highlighted target.'),
        );
      } else {
        _clearRigDrag();
      }
    });
  }

  /// [tier] null buys the planet-local derived tier; an explicit tier is the
  /// Build purchase. The controller owns the success copy for both.
  void _spawnRigTier(RigTier? tier) {
    if (_dragSource != null) return;
    _runSheetAction(
      () => _controller.spawnRig(tier: tier),
      sound: GameSound.rig,
      onSuccess: (result) {
        _selectedBayId = result.dockBayId;
        _selectionFromSpawn = true;
      },
    );
  }

  /// Shows one merge/upgrade reward from post-save committed state. A target
  /// with no committed rig (stale or rejected action) never mounts one.
  void _showMergeReward({DockBayId? bayId, MiningGridCell? cell}) {
    final state = _controller.state;
    final RigTier? tier;
    if (bayId != null) {
      tier = state.docks[state.activePlanetId]?[bayId];
    } else {
      tier = _rewardTierAt(cell!);
    }
    if (tier == null || !mounted) return;
    final rewardTier = tier;
    _mergeRewardTimer?.cancel();
    setState(() {
      _mergeReward = MiningMergeReward(
        sequence: ++_mergeRewardSequence,
        tier: rewardTier,
        bayId: bayId,
        cell: cell,
      );
    });
    _mergeRewardTimer = Timer(MiningMergeRewardOverlay.duration, () {
      assert(mounted, 'merge reward expiry fired after shell disposal');
      if (!mounted) return;
      setState(() => _mergeReward = null);
    });
  }

  RigTier? _rewardTierAt(MiningGridCell cell) {
    final site = _controller.state.sites[_openSiteId];
    if (site == null) return null;
    for (final placement in site.rigPlacements) {
      if (placement.cell == cell) return placement.tier;
    }
    return null;
  }

  /// Cancels the reward and drops it outside a setState when the caller's
  /// rebuild already covers the clear (surface/planet changes, disposal).
  void _clearMergeReward({bool notify = true}) {
    _mergeRewardTimer?.cancel();
    _mergeRewardTimer = null;
    if (_mergeReward == null) return;
    if (notify && mounted) {
      setState(() => _mergeReward = null);
    } else {
      _mergeReward = null;
    }
  }

  void _handleDockBayTap(DockBayId bayId, {MiningRigDragSource? source}) {
    if (!_initialized) return;
    final dragSource = source;
    if (dragSource == null) {
      // Ordinary taps cannot mutate or toggle selection during a drag.
      if (_dragSource != null) return;
      if (_controller.isBusy) return;
    } else {
      if (dragSource.isDockSource) {
        _mergeDockDrag(dragSource, bayId);
        return;
      }
      _recallDrag(dragSource);
      return;
    }
    final dockView = FleetDockView.from(
      state: _controller.state,
      content: _content,
      selectedBayId: _selectedBayId,
      isBusy: false,
      mergeByTap: !_selectionFromSpawn,
    );
    final tappedBay = dockView.bay(bayId);
    if (tappedBay.rig == null) {
      setState(() => _selectedBayId = null);
      unawaited(_audioManager.playSound(GameSound.reject));
      _showResult('Select an occupied rig bay.');
      return;
    }

    final selectedBayId = _selectedBayId;
    if (selectedBayId == null || selectedBayId == bayId) {
      unawaited(_audioManager.playSound(GameSound.tap));
      setState(() => _selectedBayId = selectedBayId == bayId ? null : bayId);
      return;
    }

    if (tappedBay.canMergeWithSelection) {
      // The source stays selected while saving; the merged rig takes the
      // selection on success, and on failure the source keeps it.
      _runSheetAction(
        () => _controller.mergeDockRigs(selectedBayId, bayId),
        successMessage: 'Rigs merged.',
        sound: GameSound.merge,
        onSuccess: (_) => _selectedBayId = bayId,
        onReward: () => _showMergeReward(bayId: bayId),
      );
      return;
    }

    setState(() => _selectedBayId = bayId);
    unawaited(_audioManager.playSound(GameSound.tap));
  }

  /// Dock-to-dock is merge-or-reject from the explicit source bay. It never
  /// falls back to the tap handler's selection toggle.
  void _mergeDockDrag(MiningRigDragSource source, DockBayId targetBay) {
    if (source.bayId == targetBay) {
      _rejectRigDrop('Choose two different dock bays.');
      return;
    }
    final view = FleetDockView.from(
      state: _controller.state,
      content: _content,
      selectedBayId: source.bayId,
      isBusy: _controller.isBusy,
    );
    final target = view.bay(targetBay);
    if (!target.canMergeWithSelection) {
      final targetRig = target.rig;
      if (targetRig == null) {
        // Reordering bays is not a move: cancel with a neutral hint, no reject
        // cue and no controller call.
        _showResult(emptyBayDropHint);
        return;
      }
      _rejectRigDrop(
        rigMergeFailure(source.tier, targetRig) ?? 'Rigs cannot merge.',
      );
      return;
    }
    _runSheetAction(
      () => _controller.mergeDockRigs(source.bayId!, targetBay),
      successMessage: 'Rigs merged.',
      sound: GameSound.merge,
      onSuccess: (_) => _selectedBayId = targetBay,
      onReward: () => _showMergeReward(bayId: targetBay),
    );
  }

  /// A placed rig dropped on the bay strip recalls to the first empty bay,
  /// exactly as the existing recall action; the strip is not a bay selector.
  void _recallDrag(MiningRigDragSource source) {
    final siteId = _openSiteId;
    if (siteId == null) return;
    final view = MineSiteView.from(
      state: _controller.state,
      content: _content,
      siteId: siteId,
      selectedBayId: null,
      isBusy: _controller.isBusy,
      movingFrom: source.cell,
    );
    final rig = view.rigAt(source.cell!);
    if (rig == null) {
      _rejectRigDrop('Grid cell is empty.');
      return;
    }
    if (!rig.canRecall) {
      _rejectRigDrop(rig.disabledReason ?? 'Finishing previous action…');
      return;
    }
    _runSheetAction(
      () => _controller.recallRig(siteId, source.cell!),
      successMessage: 'Rig recalled.',
      sound: GameSound.rig,
    );
  }

  void _enterSite(MiningSiteId id) {
    if (!_initialized || _controller.isBusy) return;
    _cancelRigDrag();
    _clearMergeReward(notify: false);
    _surfaceEpoch++;
    unawaited(_audioManager.playSound(GameSound.tap));
    unawaited(_audioManager.maybeStartBgm());
    setState(() {
      _openSiteId = id;
      _lastEnteredSiteId = id;
    });
  }

  /// The next-goal strip only navigates, through the same paths as the
  /// Site Deck cards and bottom navigation.
  void _openGoal(MiningGoalTarget target) {
    switch (target.kind) {
      case MiningGoalTargetKind.mineSite:
        _enterSite(target.siteId!);
      case MiningGoalTargetKind.technology:
        openTechnology(initialTrack: target.track);
      case MiningGoalTargetKind.starMap:
        _handleNavigation(MiningNavigationDestination.starMap);
      // A site step belongs to the world map's pin; the Site Deck never
      // reports one, so reaching it here is a no-op.
      case MiningGoalTargetKind.siteStep:
        return;
    }
  }

  void _leaveSite() {
    if (!mounted) return;
    unawaited(_audioManager.playSound(GameSound.tap));
    _clearMergeReward(notify: false);
    _surfaceEpoch++;
    _cancelRigDrag(notify: false);
    setState(() {
      _openSiteId = null;
      _selectedBayId = null;
      _messageAvoid = null;
    });
  }

  void _handleSiteGridCellTap(
    MiningGridCell cell, {
    DockBayId? sourceBay,
    MiningGridCell? moveFrom,
    MineSiteMoveAction? intent,
  }) {
    final siteId = _openSiteId;
    if (!_initialized || siteId == null) return;
    final explicitSource = sourceBay != null || moveFrom != null;
    // Ordinary taps cannot mutate or select during a drag; the drop
    // dispatcher consumes the session before re-entering this handler.
    if (!explicitSource && _dragSource != null) return;

    if (moveFrom != null) {
      // A live drag owns the interaction; a stale semantics node cannot
      // dispatch a second move underneath it.
      if (_dragSource != null) return;
      final moveView = MineSiteView.from(
        state: _controller.state,
        content: _content,
        siteId: siteId,
        selectedBayId: null,
        isBusy: _controller.isBusy,
        movingFrom: moveFrom,
      );
      final outcome = moveView.moveOutcome(moveFrom, cell, intent: intent);
      switch (outcome.action) {
        case MineSiteMoveAction.move:
          _runSheetAction(
            () => _controller.moveRig(siteId, moveFrom, cell),
            successMessage: 'Rig moved.',
            sound: GameSound.rig,
            placedCell: cell,
          );
          break;
        case MineSiteMoveAction.merge:
          _runSheetAction(
            () => _controller.mergePlacedRigs(siteId, moveFrom, cell),
            successMessage: 'Rigs merged.',
            sound: GameSound.merge,
            onReward: () => _showMergeReward(cell: cell),
          );
          break;
        case MineSiteMoveAction.blocked:
          _rejectRigDrop(outcome.message!);
          break;
      }
      return;
    }

    final view = MineSiteView.from(
      state: _controller.state,
      content: _content,
      siteId: siteId,
      selectedBayId: sourceBay ?? _selectedBayId,
      isBusy: _controller.isBusy,
    );
    final outcome = view.gridTapOutcome(cell);

    switch (outcome.action) {
      case MineSiteGridTapAction.deploy:
        final bay = sourceBay ?? _selectedBayId!;
        _runSheetAction(
          () => _controller.deployRig(bay, siteId, cell),
          successMessage: 'Rig deployed.',
          sound: GameSound.rig,
          placedCell: cell,
        );
        break;
      case MineSiteGridTapAction.recall:
        _runSheetAction(
          () => _controller.recallRig(siteId, cell),
          successMessage: 'Rig recalled.',
          sound: GameSound.rig,
        );
        break;
      case MineSiteGridTapAction.upgrade:
        final bay = sourceBay ?? _selectedBayId!;
        _runSheetAction(
          () => _controller.upgradePlacedRig(bay, siteId, cell),
          successMessage: 'Rig upgraded.',
          sound: GameSound.merge,
          onReward: () => _showMergeReward(cell: cell),
        );
        break;
      case MineSiteGridTapAction.blocked:
        _rejectRigDrop(outcome.message!);
        break;
    }
  }

  void _sellCargo({ModalRoute<dynamic>? initiatingRoute}) {
    if (!_initialized) return;
    if (_dragSource != null) return;
    if (_controller.isBusy) {
      unawaited(_audioManager.playSound(GameSound.reject));
      _showResult('Finishing previous action…');
      return;
    }
    final pendingOperation = _controller.sellAllCargo();
    _refreshPresentation();
    unawaited(
      pendingOperation
          .then((result) {
            if (!mounted) return;
            _preserveDockSelection();
            _refreshPresentation();
            if (result.isSuccess) {
              unawaited(HapticFeedback.lightImpact());
              unawaited(_audioManager.playSound(GameSound.sale));
            } else {
              unawaited(_audioManager.playSound(GameSound.reject));
            }
            if (result.isSuccess) {
              final kept = result.kept;
              _showResult(
                result.revenue == 0 && kept != null && kept.isNotEmpty
                    ? 'Kept in stockpile.'
                    : 'Sold ${formatMiningCash(result.revenue!)} cash.',
              );
            } else {
              _showActionFailure(
                result.message ?? 'Sale failed.',
                initiatingRoute: initiatingRoute,
              );
            }
          })
          .catchError((_) {
            if (!mounted) return;
            _refreshPresentation();
            unawaited(_audioManager.playSound(GameSound.reject));
            _showActionFailure(
              'Sale failed.',
              initiatingRoute: initiatingRoute,
            );
          }),
    );
  }

  void _preserveDockSelection() {
    final selectedBayId = _selectedBayId;
    if (selectedBayId == null) return;
    final dock = _controller.state.docks[_controller.state.activePlanetId];
    if (dock == null || dock[selectedBayId] == null) {
      _selectedBayId = null;
    }
  }

  void _handleNavigation(MiningNavigationDestination destination) {
    switch (destination) {
      case MiningNavigationDestination.siteDeck:
        _showPrimarySurface(destination);
        break;
      case MiningNavigationDestination.technology:
        openTechnology();
        break;
      case MiningNavigationDestination.stockpile:
        openStockpile();
        break;
      case MiningNavigationDestination.starMap:
        _showPrimarySurface(destination);
        break;
      case MiningNavigationDestination.settings:
        openSettings();
        break;
    }
  }

  void _showPrimarySurface(MiningNavigationDestination destination) {
    if (!_initialized) return;
    unawaited(_audioManager.playSound(GameSound.tap));
    _clearMergeReward(notify: false);
    _surfaceEpoch++;
    _cancelRigDrag(notify: false);
    setState(() {
      _selectedDestination = destination;
      _openSiteId = null;
      _selectedBayId = null;
      _messageAvoid = null;
    });
  }

  /// The header toggle's only job: swap the home view under the site-deck
  /// destination. It stays transient — navigation never resets it.
  void _selectHomeView(MiningHomeView view) {
    if (_homeView == view) return;
    unawaited(_audioManager.playSound(GameSound.tap));
    setState(() => _homeView = view);
  }

  Future<void> _runSheetAction(
    Future<MiningActionResult> Function() operation, {
    String? successMessage,
    required GameSound sound,
    void Function(MiningActionResult result)? onSuccess,
    VoidCallback? onReward,
    MiningGridCell? placedCell,
    ModalRoute<dynamic>? initiatingRoute,
  }) async {
    if (!_initialized || _controller.isBusy) return;
    final before = _controller.state;
    // Selection and reward callbacks are Mine-Site-local: if the surface
    // changed while persistence was in flight, a late success must not
    // recreate a hidden selection or reward that could deploy in another site.
    final actionSiteId = _openSiteId;
    final actionSurfaceEpoch = _surfaceEpoch;
    final mergeAction = sound == GameSound.merge;
    final pendingOperation = operation();
    _refreshPresentation();
    try {
      final result = await pendingOperation;
      if (!mounted) return;
      // A popped shell stays mounted through its exit animation, so route
      // liveness is the only evidence the menu has replaced it; a covering
      // sheet keeps the route active and the surface epoch owns that case.
      final shellCurrent = ModalRoute.of(context)?.isActive ?? true;
      final siteCurrent =
          actionSiteId != null && _openSiteId == actionSiteId && shellCurrent;
      // A merge cue and its reward belong to the surface that started them;
      // Settings/Technology cover that surface without changing _openSiteId.
      final surfaceCurrent = siteCurrent && actionSurfaceEpoch == _surfaceEpoch;
      // Selection follows the site the action started on, so a covering
      // Settings/Technology sheet cannot strand the merged bay unselected. The
      // reward and cue belong to the exact surface that started the action.
      if (result.isSuccess && siteCurrent) onSuccess?.call(result);
      if (result.isSuccess && surfaceCurrent) onReward?.call();
      if (result.isSuccess &&
          _controller.state.activePlanetId != before.activePlanetId) {
        _selectedBayId = null;
        // A different body's first site centres its map, not a site the
        // previous body entered.
        _lastEnteredSiteId = null;
        // A reward belongs to the surface and planet that showed it.
        _clearMergeReward(notify: false);
      } else {
        _preserveDockSelection();
      }
      _refreshPresentation();
      if (result.isSuccess) {
        unawaited(HapticFeedback.lightImpact());
        // Production needs no permission: the first staffed site is enough to
        // start filling storage, and the one-time preference owns the rest.
        final firstPlacement = _controller.state.sites.entries.any(
          (entry) =>
              entry.value.rigPlacements.isNotEmpty &&
              before.sites[entry.key]!.rigPlacements.isEmpty,
        );
        if (firstPlacement) {
          unawaited(_storageAlerts.requestPermissionOnce());
        }
        // First commissioning covers planet mastery and the Io completion
        // reward; it stays independent of the notification permission.
        final commissionedSiteId = _controller.state.sites.entries
            .where(
              (entry) =>
                  entry.value.commissioned &&
                  !before.sites[entry.key]!.commissioned,
            )
            .map((entry) => entry.key)
            .firstOrNull;
        // A late merge on a surface that is gone stays silent; milestone
        // precedence and every other action's cue are unchanged.
        final cue = commissionedSiteId != null
            ? GameSound.milestone
            : mergeAction && !surfaceCurrent
            ? null
            : sound;
        if (cue != null) unawaited(_audioManager.playSound(cue));
        final masteredPlanetId = result.masteredPlanetId;
        if (masteredPlanetId != null) {
          unawaited(_showPlanetMastered(masteredPlanetId));
        } else if (commissionedSiteId != null) {
          _showResult(
            '${_content.site(commissionedSiteId).name} commissioned. '
            'Motherlode never runs dry.',
            milestone: true,
            // The rig that just arrived must stay visible, not sit under it.
            avoid: _measureMessageAvoid(placedCell),
          );
        } else {
          final message = result.message ?? successMessage;
          if (message != null) {
            _showResult(message);
          }
        }
      } else {
        unawaited(_audioManager.playSound(GameSound.reject));
        _showActionFailure(
          result.message ?? 'Action failed.',
          initiatingRoute: initiatingRoute,
        );
      }
    } catch (_) {
      if (!mounted) return;
      _refreshPresentation();
      unawaited(_audioManager.playSound(GameSound.reject));
      _showActionFailure('Action failed.', initiatingRoute: initiatingRoute);
    }
  }

  /// A sheet route covering the shell hides the shell's result panel, so a
  /// failure dismisses a covering route only when it is the sheet that
  /// initiated the action and that route is still current. Navigation that
  /// arrived after the action started — including actions launched from the
  /// primary surfaces, which have no initiating route — stays intact.
  void _showActionFailure(
    String message, {
    ModalRoute<dynamic>? initiatingRoute,
  }) {
    if (initiatingRoute != null && initiatingRoute.isCurrent) {
      Navigator.of(context).pop();
    }
    _showResult(message);
  }

  /// Measures [cell] and the band heading rows on screen now; null without a
  /// cell or before the map has laid out.
  _MessageAvoid? _measureMessageAvoid(MiningGridCell? cell) {
    final rect = cell == null
        ? null
        : miningGridCellRect(_gridSurfaceKey, cell);
    if (rect == null) return null;
    // A heading row that is off screen or outside a run cuts nothing from it.
    final headings = [
      for (final band in MiningBand.values)
        ?miningGridCellRect(_gridSurfaceKey, MiningGridCell(0, band.labelRow)),
    ]..sort((a, b) => a.top.compareTo(b.top));
    return (cell: rect, headings: headings);
  }

  /// Shows the shell's one pass-through result message. Every call replaces
  /// the visible message and restarts its single four-second expiry timer;
  /// there is no queue. The panel is IgnorePointer, so it never swallows a
  /// tap, and it has no entrance/exit animation.
  void _showResult(
    String message, {
    bool milestone = false,
    _MessageAvoid? avoid,
  }) {
    if (!mounted) return;
    _messageTimer?.cancel();
    setState(() {
      _message = message;
      _messageMilestone = milestone;
      _messageAvoid = avoid;
      // A repeated message keeps the same text, so re-key the live region to
      // make screen readers announce it again.
      _messageSequence++;
    });
    _messageTimer = Timer(const Duration(seconds: 4), () {
      // Dispose cancels this timer, so a fire after disposal means that
      // cancellation regressed. Assert so tests still catch it, but return
      // instead of throwing in release: a late callback must not crash.
      assert(mounted, 'result message expiry fired after shell disposal');
      if (!mounted) return;
      setState(() {
        _message = null;
      });
    });
  }

  Future<void> _resumeMining({
    required bool wasBackgrounded,
    required int lifecycleEpoch,
    required DateTime atUtc,
  }) async {
    if (!_initialized) return;
    final summary = await _controller.resume(atUtc: atUtc);
    if (!mounted) return;
    final stillCurrent =
        lifecycleEpoch == _lifecycleEpoch &&
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
    if (!stillCurrent) {
      // A second hide/inactive superseded this resume. A real background
      // report is retained for the next genuine foreground return; a
      // transient inactive summary keeps its silent contract and is dropped.
      if (wasBackgrounded) {
        _deferredReturnSummary = _mergeReturnSummaries(
          _deferredReturnSummary,
          summary,
        );
      }
      _refreshPresentation(announceCargo: false);
      // Inactive can still mean visible (a system dialog or shade), and the
      // paused event that preceded this resume already cancelled the timer.
      if (WidgetsBinding.instance.lifecycleState ==
          AppLifecycleState.inactive) {
        _startRefreshTimer();
      }
      return;
    }
    _refreshPresentation(announceCargo: false);
    _startRefreshTimer();
    final hadDeferred = _deferredReturnSummary != null;
    if (wasBackgrounded || hadDeferred) {
      final report = _mergeReturnSummaries(_deferredReturnSummary, summary);
      _deferredReturnSummary = null;
      if (report != null && !_isBackgrounded()) {
        await _showOfflineReturn(report);
      }
    }
  }

  /// Sums the production windows of two away reports without changing saved
  /// state; used when a stale resume's report is carried to the next real
  /// resume instead of being shown or lost.
  static OfflineProductionSummary? _mergeReturnSummaries(
    OfflineProductionSummary? first,
    OfflineProductionSummary? second,
  ) => mergeOfflineProductionSummaries(first, second);

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _lifecycleEpoch++;
    switch (state) {
      case AppLifecycleState.inactive:
        // Transient focus loss: system dialogs, the notification shade,
        // and the hidden → inactive → resumed path back from the
        // background all report inactive. Checkpointing here would consume
        // the away window before resume() can report it, so the foreground
        // timer simply keeps accruing.
        break;
      case AppLifecycleState.paused:
      case AppLifecycleState.hidden:
        _refreshTimer?.cancel();
        _refreshTimer = null;
        // Android reports paused then hidden on one trip to the
        // background; only the first backgrounded event checkpoints and
        // schedules.
        if (_initialized && !_backgrounded) {
          _backgrounded = true;
          // Any drag belongs to the foreground surface; backgrounding clears
          // it silently before a late completion can dispatch.
          _cancelRigDrag(notify: false);
          // Any live or deferred strike belongs to the foreground; invalidate
          // it before a possible resume/rehide race can leave tickers running.
          _impactEpoch++;
          unawaited(
            _checkpoint(atUtc: _nowUtc()).whenComplete(_scheduleStorageAlert),
          );
          _refreshPresentation(announceCargo: false);
        }
        break;
      case AppLifecycleState.resumed:
        // The player is back: a pending storage-full alert is obsolete.
        unawaited(_storageAlerts.cancel());
        unawaited(
          _resumeMining(
            wasBackgrounded: _backgrounded,
            lifecycleEpoch: _lifecycleEpoch,
            atUtc: _nowUtc(),
          ),
        );
        _backgrounded = false;
        break;
      default:
        break;
    }
    _audioManager.handleLifecycleChange(state);
  }

  @override
  void dispose() {
    _refreshTimer?.cancel();
    _messageTimer?.cancel();
    _mergeRewardTimer?.cancel();
    _mergeReward = null;
    _dragSource = null;
    _dragPointerReleased = false;
    // The ghost lives in the root overlay and outlives this shell, so notifying
    // it while the tree is locked would call its setState mid-unmount. The
    // pop-time cancel already hid it; only the notifier is released here.
    _visibleDragSession.dispose();
    _displayNotifier.dispose();
    WidgetsBinding.instance.removeObserver(this);
    if (_initialized) {
      // Leaving the mining surface hands the alert off: the player may
      // quit the app from the main menu, so the projection is armed from
      // the latest state rather than waiting for a background event that
      // only the menu would see.
      unawaited(_checkpoint(accrue: false).whenComplete(_projectStorageAlert));
    }
    if (_createdAudioManager) unawaited(_audioManager.dispose());
    super.dispose();
  }

  /// Best-effort lifecycle checkpoint. The next load re-accrues if storage
  /// rejects this write.
  Future<void> _checkpoint({bool accrue = true, DateTime? atUtc}) {
    return _controller.checkpoint(accrue: accrue, atUtc: atUtc).catchError((
      error,
      stackTrace,
    ) {
      if (kDebugMode) {
        debugPrint('Mining lifecycle checkpoint failed: $error\n$stackTrace');
      }
    });
  }

  /// Whether the app is currently in a backgrounded lifecycle state.
  /// A null state (before the first event) is treated as foreground.
  static bool _isBackgrounded() =>
      WidgetsBinding.instance.lifecycleState == AppLifecycleState.paused ||
      WidgetsBinding.instance.lifecycleState == AppLifecycleState.hidden ||
      WidgetsBinding.instance.lifecycleState == AppLifecycleState.detached;

  /// Projects the storage-full notification from the post-checkpoint state.
  /// Runs only while still mounted, initialized, and backgrounded, so a slow
  /// checkpoint losing the resume race — or a transient inactive — never
  /// schedules a late alert.
  Future<void> _scheduleStorageAlert() async {
    if (!mounted || !_initialized || !_isBackgrounded()) return;
    await _projectStorageAlert();
  }

  /// Arms or clears the single pending alert from the latest state. Callers
  /// decide whether the current lifecycle allows scheduling; dispose uses
  /// this without a foreground guard so the alert survives the shell. Only
  /// the newest shell writes: a superseded shell's late projection drops
  /// here instead of rearming the shared notification id after the
  /// reopening shell already cancelled it. A write enqueued while still
  /// the owner rechecks the lease when it runs ([StorageAlerts.ownsAlert]),
  /// and every write serializes on the shared notification-id chain, so a
  /// schedule already inside its platform call when ownership flips still
  /// lands ahead of the new owner's cancel or fresh projection.
  Future<void> _projectStorageAlert() async {
    if (!identical(_alertOwner, this)) return;
    // An unsupported platform cannot show or clear an alert.
    if (!_storageAlerts.supported) return;
    // Scheduling already no-ops while alerts are off, and the forecast is
    // pointless then. A pending alert from before they were turned off still
    // has to be cleared here, on the same serialized path.
    if (!_storageAlerts.enabled) {
      await _storageAlerts.cancel();
      return;
    }
    final next = nextStorageFull(_content, _controller.state);
    if (next == null) {
      await _storageAlerts.cancel();
      return;
    }
    await _storageAlerts.schedule(
      siteName: _content.site(next.site).name,
      planetName: _content.planet(_content.planetForSite(next.site)).name,
      atUtc: next.atUtc,
    );
  }

  /// The in-tree pass-through result panel: under the top HUD (safe-area
  /// top +160 portrait clearing Site Deck Sell through +156, +144 landscape
  /// clearing the compact Next Goal strip through +140), at most 420px wide,
  /// centered in the safe area with >=16px margins. On every surface the
  /// panel is height-bounded above the bottom chrome: the portrait Sell
  /// column, the Site Deck next-goal strip, or a navigation bar. In landscape
  /// Mine Site the usable region stops 16px left of the dock rail; when the
  /// message wrapped at that centered width would reach the Sell control, the
  /// panel anchors instead in the free region right of the measured Sell
  /// column — the compact nav ends left of it, so it stays clear of Sell, nav
  /// and rail at any height. The cargo gauge caps that strip's top, so a
  /// notice that would spill below the viewport rises only to the gauge's
  /// bottom edge; when it still cannot fit, the wider region left of the Sell
  /// (below the cash chip, above the nav) is used whenever it shows more of
  /// the message. In portrait Mine Site the same fallback applies: when the
  /// run above the Sell column cannot hold the frame plus a text line, the
  /// region left of the Sell — below the back button and cash chip, above
  /// the dock — is used whenever it shows more of the message. Every
  /// placement is height-bounded to its free run; a message that still
  /// cannot fit ends with an ellipsis instead of silently clipping.
  /// On Mine Site the panel starts below the first map row instead: under
  /// Back in portrait, under the first band heading in landscape, and left
  /// of the depth-rail column in both. A commissioning message keeps the cell
  /// its rig just filled and the band headings the map showed clear, measured
  /// once with the cell, whenever a run in its region holds a text line, and
  /// otherwise stays put ([_placeClearOf]).
  /// IgnorePointer keeps every tap flowing to the control beneath; the panel
  /// appears with no transition, so reduced motion needs no extra handling.
  /// [worldMapHome] marks the world map as the surface underneath: the
  /// message then bounds itself by the map layout — below the header and
  /// above the slot in portrait, right of the slot under the header and
  /// above the compact navigation in landscape. [homeLandscape] carries the
  /// map-capable home's shared orientation when the surface is either home
  /// view; null keeps the dimensional rule for every other surface.
  Widget _buildResultPanel(
    MediaQueryData media, {
    bool worldMapHome = false,
    bool? homeLandscape,
  }) {
    final pad = media.padding;
    final portrait = homeLandscape == null
        ? media.size.height >= media.size.width
        : !homeLandscape;
    // Scaffold's Material sets the ambient DefaultTextStyle to bodyMedium,
    // which the Sell label inherits; measure against that same style.
    final ambientTextStyle = Theme.of(context).textTheme.bodyMedium!;
    final idleShift = _mineSiteIdleShift(media);
    final cavernWidth = media.size.width - pad.right - landscapeRightRailWidth;
    var usableLeft = pad.left + 16;
    var usableRight = media.size.width - pad.right - 16;
    // Mine Site's depth rail is a right-edge column: keep the panel left of it.
    if (_openSiteId != null) {
      usableRight = math.min(
        usableRight,
        mineSiteDepthRailLeft(
              portrait ? media.size.width : cavernWidth,
              portrait ? pad.right : 0,
            ) -
            8,
      );
    }
    // The landscape Star map docks its sheet on the right: keep the panel
    // left of the slot as well as above the navigation.
    if (!portrait &&
        _selectedDestination == MiningNavigationDestination.starMap) {
      usableRight = math.min(
        usableRight,
        starMapSheetRect(media.size, media.padding, media.textScaler).left - 8,
      );
    }
    // The world map's bounds come from its own layout, the same function the
    // screen uses: the slot-free band's top in portrait, and in landscape —
    // where the slot docks bottom-left over the map — the region right of it.
    WorldMapLayout? mapLayout;
    double? mapPanelTop;
    if (worldMapHome) {
      mapLayout = worldMapLayout(media.size, pad, media.textScaler);
      mapPanelTop = portrait
          ? worldMapCanvasLayout(mapLayout).map.top
          : pad.top + worldMapLandscapeHeaderHeight + 8;
      if (!portrait) {
        usableLeft = math.max(usableLeft, mapLayout.slot.right + 8);
      }
    }
    var stepRightOfSell = false;
    final baseTop = pad.top + (portrait ? 160.0 : 144.0) + idleShift;
    // Mine Site's top row is the map's first band heading, with Back beside it
    // in portrait: the panel starts below that row instead of covering it.
    final panelTop = _openSiteId == null
        ? (mapPanelTop ?? baseTop)
        : math.max(
            baseTop,
            (portrait
                    ? portraitMineBackBottom(pad.top, idleShift)
                    : landscapeMineHeaderBottom(cavernWidth, idleShift)) +
                8,
          );
    if (!portrait && _openSiteId != null) {
      // A multiline message must never reach the landscape Sell. If the
      // panel wrapped at the centered width would touch its top edge, anchor
      // in the free region right of the Sell (still left of the rail).
      final centeredWidth = math.min(
        420.0,
        math.max(0.0, usableRight - usableLeft),
      );
      final panelBottom =
          panelTop +
          MiningShell.measureMessageHeight(
            _message!,
            panelWidth: centeredWidth,
            textScaler: media.textScaler,
            boldText: media.boldText,
          ) +
          MiningShell._panelVerticalChrome;
      final sellTop = landscapeMineSellTop(
        media.size.height,
        media.textScaler,
        ambientTextStyle,
      );
      if (panelBottom > sellTop - 8) {
        final sellRight =
            landscapeMineSellLeft(cavernWidth) +
            landscapeMineSellGuardWidth(media.textScaler, ambientTextStyle);
        usableLeft = math.max(usableLeft, sellRight + 12);
        stepRightOfSell = true;
      }
    }
    // The free region left of the Sell column, where the panel falls back to
    // when it shows more of the message there.
    ({double left, double width, double top, double bottom})? leftOfSell;
    var panelWidth = usableRight - usableLeft;
    if (panelWidth > 420) panelWidth = 420;
    if (panelWidth < 0) panelWidth = 0;
    var left =
        usableLeft +
        (stepRightOfSell ? 0.0 : (usableRight - usableLeft - panelWidth) / 2);
    var top = panelTop;
    var maxPanelHeight = double.infinity;
    if (stepRightOfSell) {
      // The stepped strip's only top chrome is the cargo gauge pinned to the
      // cavern's right edge, so the panel may rise no higher than its bottom.
      // When the notice cannot fit that run, the fallback is the region left
      // of the Sell — below the cash chip, above the compact nav — which is
      // wider and usually holds more of the message. Each candidate is
      // bounded to its free vertical run; the larger visible share wins.
      var topLimit = math.max(
        pad.top + 8,
        landscapeMineCargoBottom + 8 + idleShift,
      );
      var bottomLimit = media.size.height - pad.bottom - 8;
      var panelHeight =
          MiningShell.measureMessageHeight(
            _message!,
            panelWidth: panelWidth,
            textScaler: media.textScaler,
            boldText: media.boldText,
          ) +
          MiningShell._panelVerticalChrome;
      final fit = math.min(1.0, (bottomLimit - topLimit) / panelHeight);
      final leftWidth = math.min(
        420.0,
        landscapeMineSellLeft(cavernWidth) - 12 - (pad.left + 16),
      );
      if (leftWidth > 0) {
        final leftTopLimit = math.max(
          pad.top + 8,
          landscapeMineCashChipBottom + 8 + idleShift,
        );
        final leftBottomLimit =
            landscapeMineNavTop(media.size.height, pad.bottom) - 8;
        leftOfSell = (
          left: pad.left + 16,
          width: leftWidth,
          top: leftTopLimit,
          bottom: leftBottomLimit,
        );
        final leftHeight =
            MiningShell.measureMessageHeight(
              _message!,
              panelWidth: leftWidth,
              textScaler: media.textScaler,
              boldText: media.boldText,
            ) +
            MiningShell._panelVerticalChrome;
        if (leftHeight > 0 &&
            math.min(1.0, (leftBottomLimit - leftTopLimit) / leftHeight) >
                fit) {
          left = pad.left + 16;
          panelWidth = leftWidth;
          topLimit = leftTopLimit;
          bottomLimit = leftBottomLimit;
          panelHeight = leftHeight;
        }
      }
      top = math.max(topLimit, math.min(top, bottomLimit - panelHeight));
      maxPanelHeight = math.max(0.0, bottomLimit - top);
    } else {
      // Portrait and the non-Mine-Site landscape surfaces span the full
      // height, so cap the panel above their bottom chrome (Sell column,
      // next-goal strip, or navigation) instead of letting it cover controls.
      final bottomChromeTop = _bottomChromeTop(
        media,
        portrait,
        mapLayout: mapLayout,
        // A non-null homeLandscape means the surface is a map-capable
        // home's Sites view — the same signal that gives it the shared
        // orientation and the compact landscape navigation.
        hasMap: homeLandscape != null,
      );
      if (bottomChromeTop != null) {
        maxPanelHeight = math.max(0.0, bottomChromeTop - 8 - top);
      }
      if (portrait &&
          (_selectedDestination == MiningNavigationDestination.starMap ||
              mapLayout != null) &&
          MiningShell.measureMessageHeight(
                    _message!,
                    panelWidth: panelWidth,
                    textScaler: media.textScaler,
                    boldText: media.boldText,
                  ) +
                  MiningShell._panelVerticalChrome >
              maxPanelHeight) {
        // Large text on a small phone leaves no readable run above the sheet;
        // taps pass through, so the message may cover the sheet's top instead.
        maxPanelHeight = math.max(
          0.0,
          media.size.height - pad.bottom - MiningNavigationBar.height - 8 - top,
        );
      }
      if (portrait && _openSiteId != null) {
        // The portrait twin of the landscape left-of-Sell fallback: when the
        // capped run above the Sell column cannot hold the frame plus a text
        // line, the region left of the Sell — below the back button and cash
        // chip, above the dock — shows more of the message. Each candidate
        // is bounded to its free vertical run; the larger visible share wins.
        final sellLeft = portraitMineSellLeft(
          media.size.width,
          media.textScaler,
          ambientTextStyle,
          media.boldText,
          media.letterSpacingOverride,
          media.wordSpacingOverride,
        );
        final leftWidth = math.min(420.0, sellLeft - 12 - (pad.left + 16));
        if (leftWidth > 0) {
          final leftTopLimit = math.max(
            pad.top + 8,
            portraitMineBackBottom(pad.top, idleShift) + 8,
          );
          final leftBottomLimit =
              portraitMineDockTop(media.size.height, pad.bottom) - 8;
          leftOfSell = (
            left: pad.left + 16,
            width: leftWidth,
            top: leftTopLimit,
            bottom: leftBottomLimit,
          );
          final panelHeight =
              MiningShell.measureMessageHeight(
                _message!,
                panelWidth: panelWidth,
                textScaler: media.textScaler,
                boldText: media.boldText,
              ) +
              MiningShell._panelVerticalChrome;
          final leftHeight =
              MiningShell.measureMessageHeight(
                _message!,
                panelWidth: leftWidth,
                textScaler: media.textScaler,
                boldText: media.boldText,
              ) +
              MiningShell._panelVerticalChrome;
          if (leftHeight > 0 &&
              math.min(1.0, (leftBottomLimit - leftTopLimit) / leftHeight) >
                  math.min(1.0, maxPanelHeight / panelHeight)) {
            left = pad.left + 16;
            panelWidth = leftWidth;
            top = leftTopLimit;
            maxPanelHeight = math.max(0.0, leftBottomLimit - leftTopLimit);
          }
        }
      }
    }
    // The cell a milestone's rig just filled and the band headings stay
    // visible: a panel that would cover one moves clear of it inside its
    // region (see [_placeClearOf]).
    final avoid = _messageAvoid;
    if (avoid != null) {
      final runBottom = maxPanelHeight.isFinite
          ? top + maxPanelHeight
          : landscapeMineSellTop(
                  media.size.height,
                  media.textScaler,
                  ambientTextStyle,
                ) -
                8;
      final clear = _placeClearOf(avoid, media, [
        (left: left, width: panelWidth, top: top, bottom: runBottom),
        ?leftOfSell,
      ]);
      if (clear != null) {
        left = clear.left;
        panelWidth = clear.width;
        top = clear.top;
        maxPanelHeight = clear.height;
      }
    }
    final messageStyle = _messageMilestone
        ? MiningShell._messageStyle.copyWith(color: MiningTheme.warning)
        : MiningShell._messageStyle;
    int? maxLines;
    if (maxPanelHeight.isFinite) {
      final available = maxPanelHeight - MiningShell._panelVerticalChrome;
      final textHeight = MiningShell.measureMessageHeight(
        _message!,
        panelWidth: panelWidth,
        textScaler: media.textScaler,
        boldText: media.boldText,
      );
      if (textHeight > available + .01) {
        final lineHeight = MiningShell._messageLineHeight(
          _message!,
          panelWidth: panelWidth,
          textScaler: media.textScaler,
          boldText: media.boldText,
        );
        maxLines = lineHeight <= 0
            ? 1
            : math.max(1, (available / lineHeight).floor());
      }
    }
    return Positioned(
      left: left,
      top: top,
      width: panelWidth,
      child: IgnorePointer(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: maxPanelHeight),
          child: Container(
            key: const Key('mining-result-panel'),
            decoration: BoxDecoration(
              color: MiningTheme.panel,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: _messageMilestone
                    ? MiningTheme.warning
                    : MiningTheme.accent,
                width: MiningShell._panelBorderWidth,
              ),
            ),
            padding: MiningShell._panelPadding,
            child: Semantics(
              // Re-keying replaces the live-region node so a repeated message
              // is announced again instead of being treated as unchanged.
              key: ValueKey(_messageSequence),
              liveRegion: true,
              child: DefaultTextStyle(
                style: messageStyle,
                child: Text(
                  _message!,
                  style: messageStyle,
                  maxLines: maxLines,
                  overflow: maxLines == null ? null : TextOverflow.ellipsis,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// Where a message panel goes so it does not hide [avoid]'s cell (the one a
  /// rig just filled) or its band headings, always inside one of [regions]:
  /// null when the first region already clears both, or when no run holds even
  /// one text line (the panel then stays put). Each region is the free
  /// rectangle a panel may use. Inside one that the cell crosses, the runs
  /// above and below the cell are candidates, clamped to the region; the one
  /// showing the larger share of the message wins, below before above and
  /// earlier regions first. A region the cell misses entirely is a candidate
  /// as a whole, so the resting panel also moves off a heading when the cell
  /// is not under it. A short run ends the message with an ellipsis. Every run
  /// is cut around the headings; a first region whose panel would cover one
  /// is not clear. When no heading-free run holds a text line the search
  /// repeats with [avoidHeadings] false, so the message may then cover a
  /// heading but still clears the cell whenever a run holds a line.
  ({double left, double width, double top, double height})? _placeClearOf(
    _MessageAvoid avoid,
    MediaQueryData media,
    List<({double left, double width, double top, double bottom})> regions, {
    bool avoidHeadings = true,
  }) {
    double fullHeight(double width) =>
        MiningShell.measureMessageHeight(
          _message!,
          panelWidth: width,
          textScaler: media.textScaler,
          boldText: media.boldText,
        ) +
        MiningShell._panelVerticalChrome;
    final cell = avoid.cell;
    final headings = avoidHeadings ? avoid.headings : const <Rect>[];
    bool crosses(({double left, double width, double top, double bottom}) r) =>
        cell.left < r.left + r.width && cell.right > r.left;
    final first = regions.first;
    final restBottom = math.min(
      first.top + fullHeight(first.width),
      first.bottom,
    );
    if ((!crosses(first) ||
            cell.top >= restBottom ||
            cell.bottom <= first.top) &&
        !headings.any(
          (row) => row.top < restBottom && row.bottom > first.top,
        )) {
      return null;
    }
    ({double left, double width, double top, double height})? best;
    var bestShare = 0.0;
    for (final region in regions) {
      final full = fullHeight(region.width);
      final oneLine =
          MiningShell._messageLineHeight(
            _message!,
            panelWidth: region.width,
            textScaler: media.textScaler,
            boldText: media.boldText,
          ) +
          MiningShell._panelVerticalChrome;
      // Clamped to the region: a cell beyond it must not pull the panel out.
      final runs = crosses(region)
          ? [
              (
                top: math.max(cell.bottom + 4, region.top),
                bottom: region.bottom,
              ),
              (top: region.top, bottom: math.min(cell.top - 4, region.bottom)),
            ]
          : [(top: region.top, bottom: region.bottom)];
      for (final run in [
        for (final run in runs) ..._cutAround(run, headings),
      ]) {
        final height = run.bottom - run.top;
        final share = math.min(1.0, height / full);
        if (height >= oneLine && share > bestShare) {
          bestShare = share;
          best = (
            left: region.left,
            width: region.width,
            top: run.top,
            height: height,
          );
        }
      }
    }
    return best ??
        (avoidHeadings
            ? _placeClearOf(avoid, media, regions, avoidHeadings: false)
            : null);
  }

  /// The parts of vertical [run] left between [rows] (sorted top to bottom),
  /// each kept 4dp clear of the row, in the order they appear.
  static List<({double top, double bottom})> _cutAround(
    ({double top, double bottom}) run,
    List<Rect> rows,
  ) {
    var top = run.top;
    final gaps = <({double top, double bottom})>[];
    for (final row in rows) {
      if (row.bottom + 4 <= top || row.top - 4 >= run.bottom) continue;
      gaps.add((top: top, bottom: row.top - 4));
      top = row.bottom + 4;
    }
    return [...gaps, (top: top, bottom: run.bottom)];
  }

  /// Top chrome the open Mine Site's idle hint strip consumes, so the result
  /// panel and its landscape fallbacks start below the strip instead of over
  /// it. Zero on every other surface and on the shipped unlimited build.
  double _mineSiteIdleShift(MediaQueryData media) {
    final siteId = _openSiteId;
    if (siteId == null) return 0;
    final metrics = SiteMetrics.of(
      content: _content,
      site: _content.site(siteId),
      progress: _displayState.sites[siteId]!,
      technology: _displayState.technology,
    );
    if (media.orientation == Orientation.portrait) {
      return mineSiteIdleHintShift(
        idleRigCount: metrics.idleRigCount,
        textScaler: media.textScaler,
        baseStyle: Theme.of(context).textTheme.bodyMedium,
      );
    }
    return mineSiteLandscapeIdleChromeShift(
      idleRigCount: metrics.idleRigCount,
      textScaler: media.textScaler,
      topInset: media.padding.top,
      baseTop: landscapeMineTopChromeTop,
      baseStyle: Theme.of(context).textTheme.bodyMedium,
    );
  }

  /// Top edge of the active surface's bottom chrome, or null when the
  /// landscape Mine Site placement already bounds the panel itself.
  /// [mapLayout] is the world map's layout while it is the home surface:
  /// portrait bounds above the slot, landscape above the compact navigation.
  /// [hasMap] marks a map-capable home body under the Site Deck, whose
  /// landscape navigation is the compact bar; a body without a map keeps
  /// the full-height one.
  double? _bottomChromeTop(
    MediaQueryData media,
    bool portrait, {
    WorldMapLayout? mapLayout,
    bool hasMap = false,
  }) {
    if (mapLayout != null) {
      if (portrait) {
        return worldMapCanvasLayout(mapLayout).map.bottom;
      }
      return media.size.height -
          media.padding.bottom -
          MiningNavigationBar.compactHeight;
    }
    if (_selectedDestination == MiningNavigationDestination.starMap) {
      if (portrait) {
        return starMapSheetRect(
          media.size,
          media.padding,
          media.textScaler,
        ).top;
      }
      return media.size.height -
          media.padding.bottom -
          MiningNavigationBar.height;
    }
    if (_openSiteId == null) {
      return siteDeckResultPanelBottomTop(
        media.size.height,
        media.padding.bottom,
        landscape: !portrait,
        hasGoal: true,
        hasMap: hasMap,
      );
    }
    if (!portrait) return null;
    return portraitMineSellTop(
      media.size.height,
      media.padding.bottom,
      media.textScaler,
      Theme.of(context).textTheme.bodyMedium!,
    );
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    _reducedMotion = media.disableAnimations;
    final impactEpoch = _impactEpoch;
    // Whether the home surface under the result panel is the world map; the
    // panel's bounds come from the map layout only then. [homeLandscape] is
    // the map-capable home's shared orientation — set on either the Map or
    // the Sites view — so a narrow square takes landscape panel bounds on
    // both; every other surface keeps dimensional orientation.
    var worldMapHome = false;
    bool? homeLandscape;
    final Widget surface;
    if (!_initialized) {
      surface = ColoredBox(
        key: Key('mining-shell-loading'),
        color: Color(0xFF07111E),
        child: SafeArea(
          child: Center(
            child: _initializationFailed
                ? Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Text(
                        'Mining storage is unavailable.',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: MiningTheme.primaryText,
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 16),
                      OutlinedButton(
                        key: const Key('mining-shell-retry'),
                        onPressed: _retryInitialization,
                        child: const Text('Retry'),
                      ),
                    ],
                  )
                : Semantics(
                    liveRegion: true,
                    label: 'Loading mining operation',
                    child: CircularProgressIndicator(color: Colors.cyanAccent),
                  ),
          ),
        ),
      );
    } else {
      final siteId = _openSiteId;
      if (_selectedDestination == MiningNavigationDestination.starMap) {
        final totals = activePlanetTotals(_content, _displayState);
        surface = StarMapScreen(
          cash: _displayState.cash,
          cargo: totals.cargo,
          capacity: totals.capacity,
          projectedValue: totals.projectedValue,
          view: StarMapView.from(
            state: _displayState,
            content: _content,
            isBusy: _controller.isBusy,
          ),
          content: _content,
          onSurvey: _surveyPlanet,
          onUnlock: _unlockPlanet,
          onTravel: _travelToPlanet,
          onRelaunch: _openRelaunchSheet,
          onDestinationSelected: _handleNavigation,
        );
      } else if (siteId == null) {
        final siteDeck = SiteDeckView.from(
          state: _displayState,
          content: _content,
          isBusy: _controller.isBusy,
          projectTimeToFull: _sceneSheetDepth == 0,
        );
        final nextGoal = MiningNextGoalView.from(
          state: _displayState,
          content: _content,
          sellableValue: siteDeck.sale.projectedValue,
        );
        worldMapHome = siteDeck.hasMap && _homeView == MiningHomeView.map;
        if (siteDeck.hasMap) {
          homeLandscape = worldMapUsesLandscape(media.size, media.padding);
        }
        if (worldMapHome) {
          surface = WorldMapScreen(
            view: siteDeck,
            cash: _displayState.cash,
            onEnterSite: _enterSite,
            onSurveySite: _surveySite,
            onBuildSite: _buildSite,
            onSellCargo: _sellCargo,
            onShowSiteDeck: () => _selectHomeView(MiningHomeView.sites),
            onDestinationSelected: _handleNavigation,
            nextGoal: nextGoal,
            onGoalSelected: _openGoal,
            initialSiteId: _lastEnteredSiteId,
            reducedMotion: _reducedMotion,
          );
        } else {
          surface = SiteDeckScreen(
            view: siteDeck,
            cash: _displayState.cash,
            onEnterSite: _enterSite,
            onSurveySite: _surveySite,
            onBuildSite: _buildSite,
            onSellCargo: _sellCargo,
            onShowWorldMap: () => _selectHomeView(MiningHomeView.map),
            onDestinationSelected: _handleNavigation,
            nextGoal: nextGoal,
            onGoalSelected: _openGoal,
          );
        }
      } else {
        final drag = _dragSource;
        // A dock source projects its own bay over the tap selection; a placed
        // source projects no bay and lights placed merges through the view.
        final projectedBayId = drag == null
            ? _selectedBayId
            : drag.projectedBayId;
        final fleetDock = FleetDockView.from(
          state: _displayState,
          content: _content,
          selectedBayId: projectedBayId,
          isBusy: _controller.isBusy,
          mergeByTap: drag != null || !_selectionFromSpawn,
        );
        final mineSite = MineSiteView.from(
          state: _displayState,
          content: _content,
          siteId: siteId,
          selectedBayId: projectedBayId,
          isBusy: _controller.isBusy,
          movingFrom: drag?.cell,
        );
        surface = MineSiteScreen(
          gridSurfaceKey: _gridSurfaceKey,
          view: mineSite,
          fleetDock: fleetDock,
          cash: _displayState.cash,
          reducedMotion: _reducedMotion,
          impactSequence: _miningImpactSequence,
          impactEpoch: impactEpoch,
          onMiningImpact: () => _playMiningImpact(impactEpoch),
          onGridCellTap: _handleSiteGridCellTap,
          onRigMove: (from, to, intent) {
            if (_selectedBayId != null) return;
            _handleSiteGridCellTap(to, moveFrom: from, intent: intent);
          },
          onBayTap: _handleDockBayTap,
          dragSource: drag,
          mergeReward: _mergeReward,
          resolveDragSource: _resolveRigDragToken,
          visibleDragSession: _visibleDragSession,
          onDragStart: _beginRigDrag,
          onDragEnd: _endRigDrag,
          onGridDrop: _dispatchRigGridDrop,
          onBayDrop: _dispatchRigBayDrop,
          onSpawnRig: _spawnRig,
          onBuildRig: _spawnRigTier,
          onSellCargo: _sellCargo,
          onBack: _leaveSite,
          onSettings: openSettings,
          onDestinationSelected: _handleNavigation,
        );
      }
    }
    return PopScope(
      // Leaving the mining route ends any live drag: its ghost draws in the
      // root overlay, and a quick release must not reach the grid target
      // while the menu is already showing.
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) _cancelRigDrag();
      },
      child: Scaffold(
        backgroundColor: const Color(0xFF07111E),
        body: Stack(
          children: [
            Positioned.fill(
              child: Listener(
                behavior: HitTestBehavior.opaque,
                onPointerDown: (_) {
                  if (_initialized) unawaited(_audioManager.maybeStartBgm());
                },
                onPointerUp: _handleShellPointerUp,
                onPointerCancel: _handleShellPointerCancel,
                child: surface,
              ),
            ),
            if (_message != null)
              _buildResultPanel(
                media,
                worldMapHome: worldMapHome,
                homeLandscape: homeLandscape,
              ),
          ],
        ),
      ),
    );
  }
}

/// What a milestone message keeps clear of, in screen coordinates: the cell
/// its rig just filled and the band heading rows the map shows (one cell tall
/// each, top to bottom), all measured at the moment the message shows.
typedef _MessageAvoid = ({Rect cell, List<Rect> headings});

class _MiningDisplayNotifier extends ValueNotifier<MiningSave> {
  _MiningDisplayNotifier(super.value);

  void refresh(MiningSave state) {
    if (value == state) {
      notifyListeners();
    } else {
      value = state;
    }
  }
}
