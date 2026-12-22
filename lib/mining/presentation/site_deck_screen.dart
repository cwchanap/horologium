import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:horologium/mining/mining_content.dart';
import 'package:horologium/mining/mining_state.dart';
import 'package:horologium/mining/next_goal_view.dart';
import 'package:horologium/mining/presentation/mining_dashed_border.dart';
import 'package:horologium/mining/presentation/mining_hex.dart';
import 'package:horologium/mining/presentation/mining_hud.dart';
import 'package:horologium/mining/presentation/mining_navigation.dart';
import 'package:horologium/mining/presentation/mining_next_goal_strip.dart';
import 'package:horologium/mining/presentation/mining_theme.dart';
import 'package:horologium/mining/presentation/mining_visuals.dart';
import 'package:horologium/mining/site_deck_view.dart';

class SiteDeckScreen extends StatelessWidget {
  const SiteDeckScreen({
    super.key,
    required this.view,
    required this.onEnterSite,
    required this.onSurveySite,
    required this.onBuildSite,
    required this.onSellCargo,
    required this.onDestinationSelected,
    this.cash = 0,
    this.selectedDestination = MiningNavigationDestination.siteDeck,
    this.nextGoal,
    this.onGoalSelected,
  });

  final SiteDeckView view;
  final ValueChanged<MiningSiteId> onEnterSite;
  final ValueChanged<MiningSiteId> onSurveySite;
  final ValueChanged<MiningSiteId> onBuildSite;
  final VoidCallback onSellCargo;
  final ValueChanged<MiningNavigationDestination> onDestinationSelected;
  final int cash;
  final MiningNavigationDestination selectedDestination;

  /// When non-null, the Site Deck shows the next-goal strip.
  final MiningNextGoalView? nextGoal;
  final ValueChanged<MiningGoalTarget>? onGoalSelected;

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final landscape = size.width > size.height;
    if (!landscape) {
      return _PortraitSiteDeck(
        view: view,
        cash: cash,
        selectedDestination: selectedDestination,
        onEnterSite: onEnterSite,
        onSurveySite: onSurveySite,
        onBuildSite: onBuildSite,
        onSellCargo: onSellCargo,
        onDestinationSelected: onDestinationSelected,
        nextGoal: nextGoal,
        onGoalSelected: onGoalSelected,
      );
    }
    final goal = nextGoal;
    return ColoredBox(
      key: const Key('mining-shell-placeholder'),
      color: const Color(0xFF07111E),
      child: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
              child: Row(
                children: [
                  Expanded(
                    child: MiningHud(
                      planetName: view.planetName,
                      cash: cash,
                      operationalSites: view.sites
                          .where((card) => card.isOperational)
                          .length,
                      totalSites: view.siteCount,
                      cargo: view.totalCargo,
                      capacity: view.totalCapacity,
                      cargoValue: view.projectedValue,
                      rate: view.totalRate,
                    ),
                  ),
                  const SizedBox(width: 8),
                  _SiteDeckSellAction(view: view, onSellCargo: onSellCargo),
                ],
              ),
            ),
            if (goal != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 4),
                child: MiningNextGoalStrip(
                  key: const Key('site-deck-next-goal'),
                  goal: goal,
                  compact: true,
                  onSelected: onGoalSelected,
                ),
              ),
            Expanded(
              child: ListView.separated(
                key: const Key('site-deck-scroll'),
                padding: const EdgeInsets.all(12),
                itemCount: view.sites.length,
                separatorBuilder: (_, _) => const SizedBox(height: 9),
                itemBuilder: (context, index) => _SiteCard(
                  card: view.sites[index],
                  onEnter: () => onEnterSite(view.sites[index].id),
                  onSurvey: () => onSurveySite(view.sites[index].id),
                  onBuild: () => onBuildSite(view.sites[index].id),
                ),
              ),
            ),
            MiningNavigationBar(
              selected: selectedDestination,
              onDestinationSelected: onDestinationSelected,
            ),
          ],
        ),
      ),
    );
  }
}

class _PortraitSiteDeck extends StatelessWidget {
  const _PortraitSiteDeck({
    required this.view,
    required this.cash,
    required this.selectedDestination,
    required this.onEnterSite,
    required this.onSurveySite,
    required this.onBuildSite,
    required this.onSellCargo,
    required this.onDestinationSelected,
    required this.nextGoal,
    required this.onGoalSelected,
  });

  final SiteDeckView view;
  final int cash;
  final MiningNavigationDestination selectedDestination;
  final ValueChanged<MiningSiteId> onEnterSite;
  final ValueChanged<MiningSiteId> onSurveySite;
  final ValueChanged<MiningSiteId> onBuildSite;
  final VoidCallback onSellCargo;
  final ValueChanged<MiningNavigationDestination> onDestinationSelected;
  final MiningNextGoalView? nextGoal;
  final ValueChanged<MiningGoalTarget>? onGoalSelected;

  /// Bottom navigation height reserved under the card list.
  static const _navReserve = 96.0;
  static const _goalHeight = 76.0;
  static const _goalGap = 8.0;

  @override
  Widget build(BuildContext context) {
    final pad = MediaQuery.paddingOf(context);
    final goal = nextGoal;
    final scrollBottom = goal == null
        ? _navReserve
        : _navReserve + _goalGap + _goalHeight + _goalGap;
    return ColoredBox(
      key: const Key('mining-shell-placeholder'),
      color: const Color(0xFF060A10),
      child: Stack(
        children: [
          Positioned(
            left: 0,
            right: 0,
            top: 0,
            height: 196,
            child: Opacity(
              key: const Key('site-deck-header-art'),
              opacity: .55,
              child: Image.asset(
                MiningVisuals.offlineHero,
                fit: BoxFit.cover,
                alignment: const Alignment(.2, 0),
              ),
            ),
          ),
          const Positioned(
            left: 0,
            right: 0,
            top: 0,
            height: 196,
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: [Color.fromRGBO(6, 10, 16, .55), Color(0xF7060A10)],
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                ),
              ),
            ),
          ),
          Positioned(
            top: 54 + pad.top,
            left: 0,
            child: MiningCashChip(cash: cash),
          ),
          Positioned(
            top: 50 + pad.top,
            right: 12,
            child: MiningCargoGauge(
              cargo: view.totalCargo,
              capacity: view.totalCapacity,
              projectedValue: view.projectedValue,
              size: 80,
            ),
          ),
          Positioned(
            left: 16,
            right: 104,
            top: 108 + pad.top,
            height: 48,
            child: Row(
              children: [
                Expanded(
                  child: _PlanetProgress(
                    key: const Key('site-deck-planet-progress'),
                    view: view,
                  ),
                ),
                const SizedBox(width: 8),
                SizedBox(
                  width: 80,
                  height: 48,
                  child: _SiteDeckSellAction(
                    view: view,
                    onSellCargo: onSellCargo,
                  ),
                ),
              ],
            ),
          ),
          Positioned(
            left: 14,
            right: 14,
            top: 164 + pad.top,
            bottom: scrollBottom + pad.bottom,
            child: SingleChildScrollView(
              key: const Key('site-deck-scroll'),
              child: Column(
                children: [
                  for (var index = 0; index < view.sites.length; index++) ...[
                    _PrototypeSiteCard(
                      card: view.sites[index],
                      height: switch (index) {
                        0 => 216,
                        1 => 170,
                        _ => 104,
                      },
                      onEnter: () => onEnterSite(view.sites[index].id),
                      onSurvey: () => onSurveySite(view.sites[index].id),
                      onBuild: () => onBuildSite(view.sites[index].id),
                    ),
                    if (index != view.sites.length - 1)
                      const SizedBox(height: 11),
                  ],
                ],
              ),
            ),
          ),
          if (goal != null)
            Positioned(
              left: 14,
              right: 14,
              bottom: _navReserve + _goalGap + pad.bottom,
              height: _goalHeight,
              child: MiningNextGoalStrip(
                key: const Key('site-deck-next-goal'),
                goal: goal,
                onSelected: onGoalSelected,
              ),
            ),
          Positioned(
            left: 0,
            right: 0,
            bottom: pad.bottom,
            child: MiningNavigationBar(
              selected: selectedDestination,
              onDestinationSelected: onDestinationSelected,
            ),
          ),
        ],
      ),
    );
  }
}

/// Top edge of the Site Deck's bottom chrome, which the pass-through result
/// panel must stay above. Landscape hosts the full navigation inside the safe
/// area; portrait pins the navigation reserve and, when [hasGoal], the
/// next-goal strip above it.
double siteDeckResultPanelBottomTop(
  double height,
  double bottomInset, {
  required bool landscape,
  required bool hasGoal,
}) {
  if (landscape) return height - bottomInset - MiningNavigationBar.height;
  final reserved =
      _PortraitSiteDeck._navReserve +
      (hasGoal
          ? _PortraitSiteDeck._goalGap + _PortraitSiteDeck._goalHeight
          : 0);
  return height - bottomInset - reserved;
}

class _PlanetProgress extends StatelessWidget {
  const _PlanetProgress({super.key, required this.view});

  final SiteDeckView view;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Image.asset(
        view.planetAsset,
        width: 34,
        height: 34,
        errorBuilder: (context, error, stackTrace) => const SizedBox(
          width: 34,
          height: 34,
          child: Icon(Icons.public_rounded, color: Colors.white24, size: 24),
        ),
      ),
      const SizedBox(width: 9),
      Expanded(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(
                view.planetName.toUpperCase(),
                maxLines: 1,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 13,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 1.1,
                ),
              ),
            ),
            const SizedBox(height: 6),
            Row(
              children: [
                for (var index = 0; index < view.siteCount; index++) ...[
                  Container(
                    key: Key('site-deck-pip-$index'),
                    width: 26,
                    height: 3,
                    color: index < view.commissionedCount
                        ? MiningTheme.accent
                        : Colors.white24,
                  ),
                  if (index != view.siteCount - 1) const SizedBox(width: 4),
                ],
              ],
            ),
          ],
        ),
      ),
    ],
  );
}

class _PrototypeSiteCard extends StatelessWidget {
  const _PrototypeSiteCard({
    required this.card,
    required this.height,
    required this.onEnter,
    required this.onSurvey,
    required this.onBuild,
  });

  final MiningSiteCardView card;
  final double height;
  final VoidCallback onEnter;
  final VoidCallback onSurvey;
  final VoidCallback onBuild;

  @override
  Widget build(BuildContext context) {
    final silhouette =
        MiningContentRegistry.resourceSilhouettes[card.definition.resource];
    if (!card.isBuilt) {
      return _buildNonBuilt(silhouette);
    }
    final warning = _siteCardWarning(card);
    final textScaler = MediaQuery.textScalerOf(context);
    final baseStyle = Theme.of(context).textTheme.bodyMedium;
    final warningReserve = warning.isEmpty
        ? 0.0
        : _siteCardWarningTextHeight(textScaler, baseStyle) + 4;
    // The depth row shares the card's text column; measure against the real
    // width left after the 14px list gutters, 13px insets and action target.
    final depthReserve = card.openBands == 0
        ? 0.0
        : _siteDepthReserve(
            textScaler,
            baseStyle,
            MediaQuery.sizeOf(context).width - 28 - 26 - 10 - 54,
          );
    return Semantics(
      container: true,
      label: _siteCardSemantics(card),
      child: Container(
        key: Key('site-card-${card.id.name}'),
        height: height + warningReserve + depthReserve,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: card.isOperational
                ? MiningTheme.accent.withAlpha(150)
                : const Color.fromRGBO(255, 255, 255, .14),
            width: card.isOperational ? 1.5 : 1,
          ),
          boxShadow: card.isOperational
              ? const [
                  BoxShadow(
                    color: Color.fromRGBO(83, 212, 232, .1),
                    spreadRadius: 3,
                  ),
                ]
              : null,
        ),
        child: CustomPaint(
          child: SizedBox.expand(
            key: Key('site-card-${card.id.name}-art-frame'),
            child: Stack(
              fit: StackFit.expand,
              children: [
                Image.asset(
                  card.cardAsset,
                  key: Key('site-card-${card.id.name}-art'),
                  fit: BoxFit.cover,
                  errorBuilder: (context, error, stackTrace) =>
                      const SizedBox(),
                ),
                DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: card.isOperational
                          ? const [
                              Color.fromRGBO(6, 10, 16, .05),
                              Color.fromRGBO(6, 10, 16, .5),
                              Color.fromRGBO(6, 10, 16, .93),
                            ]
                          : const [
                              Color.fromRGBO(6, 10, 16, .15),
                              Color.fromRGBO(6, 10, 16, .58),
                              Color.fromRGBO(6, 10, 16, .94),
                            ],
                      stops: const [0, .55, 1],
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                    ),
                  ),
                ),
                Positioned(
                  left: 12,
                  // Step clear of the rig-slot pips; a long resource name
                  // plus the tag scales down instead of overflowing.
                  right: 12 + _rigSlotPipsWidth + 8,
                  top: 11,
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            key: Key('site-card-${card.id.name}-resource-pill'),
                            padding: const EdgeInsets.fromLTRB(6, 5, 11, 5),
                            decoration: BoxDecoration(
                              color: const Color(0xB8060A10),
                              borderRadius: BorderRadius.circular(16),
                            ),
                            child: Row(
                              children: [
                                Image.asset(
                                  card.definition.depositAsset,
                                  width: 22,
                                  height: 22,
                                ),
                                const SizedBox(width: 7),
                                Text(
                                  (silhouette?.name ?? 'Resource')
                                      .toUpperCase(),
                                  style: TextStyle(
                                    color:
                                        silhouette?.color ??
                                        MiningTheme.warning,
                                    fontSize: 11,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: 1.1,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          if (card.isCommissioned) ...[
                            const SizedBox(width: 6),
                            _CommissionedTag(
                              key: Key(
                                'site-card-${card.id.name}-commissioned',
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
                Positioned(
                  top: 14,
                  right: 12,
                  child: _RigSlotPips(
                    key: Key('site-card-${card.id.name}-rig-pips'),
                    rigs: card.deployedRigs.length,
                  ),
                ),
                if (height >= 200 && card.deployedRigs.isNotEmpty)
                  Positioned(
                    left: 22,
                    bottom: 74 + warningReserve + depthReserve,
                    child: Row(
                      children: [
                        for (final rig in card.deployedRigs) ...[
                          _RigBadge(rig: rig),
                          const SizedBox(width: 16),
                        ],
                      ],
                    ),
                  ),
                Positioned(
                  left: 13,
                  right: 13,
                  bottom: height >= 200 ? 12 : 6,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              card.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: height >= 200 ? 22 : 20,
                                fontWeight: FontWeight.w800,
                                height: 1.1,
                                letterSpacing: height >= 200 ? .44 : null,
                              ),
                            ),
                            const SizedBox(height: 10),
                            _SiteProgress(card: card),
                            if (warning.isNotEmpty) ...[
                              const SizedBox(height: 4),
                              ExcludeSemantics(
                                child: Text(
                                  warning,
                                  key: Key(
                                    'site-card-${card.id.name}-dry-warning',
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: _siteCardWarningStyle,
                                ),
                              ),
                            ],
                            if (depthReserve > 0) ...[
                              const SizedBox(height: 4),
                              _SiteDepth(card: card),
                            ],
                          ],
                        ),
                      ),
                      const SizedBox(width: 10),
                      SizedBox(
                        width: 54,
                        height: 60,
                        child: _CardAction(
                          key: Key('site-card-${card.id.name}-enter'),
                          onPressed: card.canEnter && !card.isBusy
                              ? onEnter
                              : null,
                          icon: Icons.play_arrow_rounded,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Portrait non-built card: title, resource and the shared step row in one
  /// padded column that grows from [height] instead of colliding.
  Widget _buildNonBuilt(ResourceSilhouette? silhouette) {
    return Semantics(
      container: true,
      label: _siteCardSemantics(card),
      child: Container(
        key: Key('site-card-${card.id.name}'),
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: Colors.transparent),
        ),
        child: CustomPaint(
          foregroundPainter: const MiningDashedRoundedBorderPainter(
            color: Color.fromRGBO(255, 255, 255, .18),
            radius: 18,
          ),
          child: Stack(
            key: Key('site-card-${card.id.name}-art-frame'),
            children: [
              Positioned.fill(
                child: Image.asset(
                  card.cardAsset,
                  key: Key('site-card-${card.id.name}-art'),
                  fit: BoxFit.cover,
                  opacity: const AlwaysStoppedAnimation(.48),
                  errorBuilder: (context, error, stackTrace) =>
                      const SizedBox(),
                ),
              ),
              const Positioned.fill(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: [Color(0x70060A10), Color(0x70060A10)],
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                    ),
                  ),
                ),
              ),
              ConstrainedBox(
                constraints: BoxConstraints(minHeight: height),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(13, 12, 13, 12),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.end,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        card.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: height >= 200 ? 22 : 20,
                          fontWeight: FontWeight.w800,
                          height: 1.1,
                          letterSpacing: height >= 200 ? .44 : null,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        (silhouette?.name ?? 'Resource').toUpperCase(),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: silhouette?.color ?? MiningTheme.warning,
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 1.1,
                        ),
                      ),
                      const SizedBox(height: 10),
                      _SiteStepRow(
                        card: card,
                        onSurvey: onSurvey,
                        onBuild: onBuild,
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Rig-slot pips: one per site slot, lit for each deployed rig.
const double _rigSlotPipSize = 7;
const double _rigSlotPipGap = 4;
const double _rigSlotPipsWidth =
    MiningContentRegistry.maxDeployedRigsPerSite * _rigSlotPipSize +
    (MiningContentRegistry.maxDeployedRigsPerSite - 1) * _rigSlotPipGap;

class _RigSlotPips extends StatelessWidget {
  const _RigSlotPips({super.key, required this.rigs});

  final int rigs;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (
          var index = 0;
          index < MiningContentRegistry.maxDeployedRigsPerSite;
          index++
        ) ...[
          Container(
            width: _rigSlotPipSize,
            height: _rigSlotPipSize,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: index < rigs
                  ? MiningTheme.warning
                  : const Color.fromRGBO(255, 255, 255, .24),
            ),
          ),
          if (index != MiningContentRegistry.maxDeployedRigsPerSite - 1)
            const SizedBox(width: _rigSlotPipGap),
        ],
      ],
    ),
  );
}

/// Gold tag on a card whose Motherlode has been reached.
class _CommissionedTag extends StatelessWidget {
  const _CommissionedTag({super.key});

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
      decoration: BoxDecoration(
        color: const Color(0xB8060A10),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: MiningTheme.warning.withAlpha(130)),
      ),
      child: const Text(
        'COMMISSIONED',
        maxLines: 1,
        style: TextStyle(
          color: MiningTheme.warning,
          fontSize: 9,
          fontWeight: FontWeight.w900,
          letterSpacing: .6,
        ),
      ),
    ),
  );
}

/// Shared non-built card row: yield chip, sale chip and the one compact step
/// pill. Built cards keep their progress bar and play action.
class _SiteStepRow extends StatefulWidget {
  const _SiteStepRow({
    required this.card,
    required this.onSurvey,
    required this.onBuild,
  });

  final MiningSiteCardView card;
  final VoidCallback onSurvey;
  final VoidCallback onBuild;

  @override
  State<_SiteStepRow> createState() => _SiteStepRowState();
}

class _SiteStepRowState extends State<_SiteStepRow> {
  Timer? _buildTapTimer;
  var _ignoreBuildTaps = false;

  static const _pillForeground = Color(0xFF04121A);
  static const _chipGap = 5.0;
  static const _chipHorizontalPadding = 5.0;
  static const _chipIconSize = 14.0;
  static const _chipIconGap = 4.0;
  static const _chipBorderWidth = 1.0;
  static const _pillBorderWidth = 1.0;
  // Reserves a readable pill for long prerequisite names that ellipsize.
  static const _minPillWidth = 88.0;
  static const _chipTextStyle = TextStyle(
    fontSize: 11,
    fontWeight: FontWeight.w800,
  );

  @override
  void didUpdateWidget(_SiteStepRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.card.stage != MiningSiteStage.prospect ||
        widget.card.stage != MiningSiteStage.surveyed) {
      return;
    }
    // The survey-to-build swap keeps an enabled pill under a double tap.
    _ignoreBuildTaps = true;
    _buildTapTimer?.cancel();
    _buildTapTimer = Timer(kDoubleTapTimeout, () {
      if (!mounted) return;
      setState(() => _ignoreBuildTaps = false);
    });
  }

  @override
  void dispose() {
    _buildTapTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final card = widget.card;
    final silhouette =
        MiningContentRegistry.resourceSilhouettes[card.definition.resource];
    final resourceName = silhouette?.name ?? 'Resource';
    final yieldValue = card.revealedYield?.toStringAsFixed(2);
    final yieldText = yieldValue == null ? '?' : '$yieldValue/s';
    final saleValue = formatMiningUnits(card.unitSaleValue, hpPrecision: true);
    final saleText = '+$saleValue';
    final isSurvey = card.stage == MiningSiteStage.prospect;
    final ignoreBuildTap =
        card.stage == MiningSiteStage.surveyed && _ignoreBuildTaps;
    final canTapStep = card.canStep && !ignoreBuildTap;
    final action = canTapStep
        ? _stepAction(card, onSurvey: widget.onSurvey, onBuild: widget.onBuild)
        : null;
    final blockedBySite = card.waitsForSite != null;
    final blockedBySurveying = card.waitsForSurveyingLevel != null;
    final actionLabel = isSurvey ? 'Survey' : 'Build';
    final pillLabel = card.canStep
        ? '$actionLabel for ${formatMiningCash(card.stepCost)}'
        : card.stepBlockedReason ??
              '$actionLabel for ${formatMiningCash(card.stepCost)}';
    final pillKey = Key(
      'site-card-${card.id.name}-${isSurvey ? 'survey' : 'build'}',
    );
    // Disabled pills keep the dimmed background but need a light muted
    // foreground to stay legible over the dark card art.
    final pillForeground = canTapStep
        ? _pillForeground
        : MiningTheme.secondaryText;
    const iconSize = 15.0;
    const iconGap = 4.0;
    const iconTextGap = 4.0;
    const pillPadding = 8.0;
    final pillIcons = <Widget>[];
    final String pillText;
    if (blockedBySite) {
      pillText = MiningContentRegistry.stellarMining()
          .site(card.waitsForSite!)
          .name;
      pillIcons.addAll([
        Icon(Icons.lock_rounded, size: iconSize, color: pillForeground),
        const SizedBox(width: iconGap),
        Icon(Icons.handyman_rounded, size: iconSize, color: pillForeground),
      ]);
    } else if (blockedBySurveying) {
      pillText = 'LV ${card.waitsForSurveyingLevel}';
      pillIcons.addAll([
        Icon(Icons.lock_rounded, size: iconSize, color: pillForeground),
        const SizedBox(width: iconGap),
        Icon(Icons.biotech_rounded, size: iconSize, color: pillForeground),
      ]);
    } else {
      pillText = formatMiningCompact(card.stepCost);
      pillIcons.add(
        Icon(
          isSurvey ? Icons.radar_rounded : Icons.handyman_rounded,
          size: iconSize,
          color: pillForeground,
        ),
      );
    }
    final pillIconsWidth = blockedBySite || blockedBySurveying
        ? iconSize * 2 + iconGap
        : iconSize;
    final pillTextStyle = TextStyle(
      fontFamily: 'Orbitron',
      fontSize: 13,
      fontWeight: FontWeight.w900,
      color: pillForeground,
    );
    // Reserve the scaled price's measured width so intermediate text scales
    // reflow before the pill can ellipsize the price. Long prerequisite names
    // deliberately keep the fixed minimum and ellipsize inside the pill.
    final pillReservedWidth =
        (blockedBySite
            ? _minPillWidth
            : pillPadding * 2 +
                  pillIconsWidth +
                  iconTextGap +
                  _textWidth(context, pillText, pillTextStyle)) +
        _pillBorderWidth * 2;
    final yieldChip = _chip(
      key: Key('site-card-${card.id.name}-yield'),
      icon: const Icon(
        Icons.speed_rounded,
        size: _chipIconSize,
        color: MiningTheme.accent,
      ),
      text: yieldText,
      color: MiningTheme.accent,
      tooltip: yieldValue == null
          ? 'Survey to reveal the yield'
          : 'Yield $yieldValue $resourceName per second',
    );
    final saleChip = _chip(
      key: Key('site-card-${card.id.name}-sale'),
      icon: Image.asset(
        MiningVisuals.cashIcon,
        width: _chipIconSize,
        height: _chipIconSize,
        semanticLabel: 'Cash',
        errorBuilder: (_, _, _) => const Icon(
          Icons.monetization_on_rounded,
          size: _chipIconSize,
          color: MiningTheme.warning,
        ),
      ),
      text: saleText,
      color: MiningTheme.warning,
      tooltip: 'Sells for $saleValue cash each',
    );
    final pill = Tooltip(
      message: pillLabel,
      child: Semantics(
        container: true,
        excludeSemantics: true,
        button: true,
        enabled: canTapStep,
        onTap: action,
        label: pillLabel,
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            key: pillKey,
            onTap: action,
            borderRadius: BorderRadius.circular(22),
            child: Container(
              constraints: const BoxConstraints(minHeight: 44),
              padding: const EdgeInsets.symmetric(horizontal: pillPadding),
              decoration: BoxDecoration(
                color: canTapStep
                    ? MiningTheme.warning
                    : MiningTheme.warning.withAlpha(48),
                borderRadius: BorderRadius.circular(22),
                border: Border.all(
                  color: MiningTheme.warning.withAlpha(200),
                  width: _pillBorderWidth,
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ...pillIcons,
                  const SizedBox(width: iconTextGap),
                  Flexible(
                    child: Text(
                      pillText,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: pillTextStyle,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    final stepRowKey = Key('site-card-${card.id.name}-step-row');
    final chipsWidth =
        _chipWidth(context, yieldText) +
        _chipGap +
        _chipWidth(context, saleText);
    return LayoutBuilder(
      builder: (context, constraints) {
        final reflow =
            constraints.hasBoundedWidth &&
            chipsWidth + _chipGap + pillReservedWidth > constraints.maxWidth;
        if (reflow) {
          return Column(
            key: stepRowKey,
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                spacing: _chipGap,
                runSpacing: 4,
                children: [yieldChip, saleChip],
              ),
              const SizedBox(height: 4),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [Flexible(child: pill)],
              ),
            ],
          );
        }
        return Row(
          key: stepRowKey,
          children: [
            yieldChip,
            const SizedBox(width: _chipGap),
            saleChip,
            const SizedBox(width: _chipGap),
            Flexible(
              child: Align(alignment: Alignment.centerRight, child: pill),
            ),
          ],
        );
      },
    );
  }

  double _chipWidth(BuildContext context, String text) =>
      _chipHorizontalPadding * 2 +
      _chipIconSize +
      _chipIconGap +
      _chipBorderWidth * 2 +
      _textWidth(context, text, _chipTextStyle);

  double _textWidth(BuildContext context, String text, TextStyle style) {
    var effective = DefaultTextStyle.of(context).style.merge(style);
    if (MediaQuery.boldTextOf(context)) {
      effective = effective.merge(const TextStyle(fontWeight: FontWeight.bold));
    }
    effective = effective.merge(
      TextStyle(
        letterSpacing: MediaQuery.maybeLetterSpacingOverrideOf(context),
        wordSpacing: MediaQuery.maybeWordSpacingOverrideOf(context),
      ),
    );
    final painter = TextPainter(
      text: TextSpan(text: text, style: effective),
      maxLines: 1,
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
    )..layout();
    final width = painter.width;
    painter.dispose();
    return width;
  }

  Widget _chip({
    required Key key,
    required Widget icon,
    required String text,
    required Color color,
    required String tooltip,
  }) => Semantics(
    container: true,
    excludeSemantics: true,
    label: tooltip,
    child: Tooltip(
      triggerMode: TooltipTriggerMode.tap,
      message: tooltip,
      child: Container(
        key: key,
        padding: const EdgeInsets.symmetric(
          horizontal: _chipHorizontalPadding,
          vertical: 5,
        ),
        decoration: BoxDecoration(
          color: const Color(0xB8060A10),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: color.withAlpha(90),
            width: _chipBorderWidth,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            icon,
            const SizedBox(width: _chipIconGap),
            Text(
              text,
              maxLines: 1,
              style: _chipTextStyle.copyWith(color: color),
            ),
          ],
        ),
      ),
    ),
  );
}

class _RigBadge extends StatelessWidget {
  const _RigBadge({required this.rig});

  final RigTier rig;

  @override
  Widget build(BuildContext context) => Column(
    children: [
      Image.asset(
        'assets/images/mining/rigs/${rig.name}.png',
        width: rig == RigTier.t1 ? 44 : 52,
        height: rig == RigTier.t1 ? 44 : 52,
      ),
      const SizedBox(height: 3),
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 3),
        decoration: BoxDecoration(
          color: MiningTheme.accent,
          borderRadius: BorderRadius.circular(6),
        ),
        child: Text(
          rig.name.toUpperCase(),
          style: const TextStyle(
            color: Color(0xFF04121A),
            fontSize: 9,
            fontWeight: FontWeight.w800,
          ),
        ),
      ),
    ],
  );
}

class _SiteProgress extends StatelessWidget {
  const _SiteProgress({required this.card});

  final MiningSiteCardView card;

  @override
  Widget build(BuildContext context) {
    final progress = card.capacity <= 0 ? 0.0 : card.cargo / card.capacity;
    // The bar keeps every pixel the trailing copy does not need; the copy is
    // capped so `FULL · SELL TO RESUME` scales down instead of overflowing or
    // ellipsizing the row at large text scales. FittedBox lays the text out at
    // its natural size first, so the complete string is always painted.
    return LayoutBuilder(
      builder: (context, constraints) => Row(
        children: [
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                minHeight: 8,
                value: progress.clamp(0, 1),
                color: MiningTheme.warning,
                backgroundColor: Colors.black54,
              ),
            ),
          ),
          const SizedBox(width: 8),
          ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: math.max(0, constraints.maxWidth - 48),
            ),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                card.isCargoFull
                    ? 'FULL · SELL TO RESUME'
                    : '${(progress * 100).clamp(0, 100).round()}%'
                          '${card.timeToFull == null ? '' : ' · FULL IN ${formatMiningDuration(card.timeToFull!).toUpperCase()}'}',
                maxLines: 1,
                style: const TextStyle(
                  color: MiningTheme.warning,
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _CardAction extends StatelessWidget {
  const _CardAction({super.key, required this.onPressed, required this.icon});

  final VoidCallback? onPressed;
  final IconData icon;

  @override
  Widget build(BuildContext context) => MiningHex(
    fill: onPressed == null
        ? const Color.fromRGBO(24, 255, 255, .28)
        : MiningTheme.highlight,
    border: MiningTheme.highlight,
    onTap: onPressed,
    child: SizedBox.expand(
      child: Icon(icon, color: const Color(0xFF04121A), size: 30),
    ),
  );
}

/// One pluralized dry/idle warning shared by the visible copy and semantics of
/// both Site Deck layouts. Empty when every mine still has HP.
String _siteCardWarning(MiningSiteCardView card) {
  final mines = card.dryMineCount;
  if (mines == 0) return '';
  final rigs = card.idleRigCount;
  return '$mines MINE${mines == 1 ? '' : 'S'} DRY - '
      '$rigs RIG${rigs == 1 ? '' : 'S'} IDLE';
}

const TextStyle _siteCardWarningStyle = TextStyle(
  color: MiningTheme.warning,
  fontSize: 10,
  fontWeight: FontWeight.w800,
  letterSpacing: .4,
);

/// Depth line: `DEPTH 2/4 · SEAMS · 1/2 EXHAUSTED`, or the open Motherlode's
/// unlimited form. Derived only from the shared layout's `openBands` and
/// exhaustion counts, never from commissioning.
String _siteDepthLabel(MiningSiteCardView card) {
  final open = card.openBands;
  if (open == 0) return '';
  if (open == MiningBand.values.length) return 'DEPTH 4/4 · MOTHERLODE';
  final band = MiningBand.values[open - 1];
  final exhausted = card.exhaustedCounts[band]!.clamp(0, 2);
  return 'DEPTH $open/4 · ${band.label.toUpperCase()} · '
      '$exhausted/2 EXHAUSTED';
}

/// Depth copy appended to card semantics so assistive tech hears the same
/// reached depth as the segments.
String _siteDepthSemantics(MiningSiteCardView card) {
  final open = card.openBands;
  if (open == 0) return '';
  if (open == MiningBand.values.length) {
    return ', depth 4 of 4, Motherlode never runs dry';
  }
  final band = MiningBand.values[open - 1];
  final exhausted = card.exhaustedCounts[band]!.clamp(0, 2);
  return ', depth $open of 4, ${band.label.toLowerCase()}, '
      '$exhausted of 2 exhausted';
}

const TextStyle _siteDepthLabelStyle = TextStyle(
  color: Colors.white70,
  fontSize: 9,
  fontWeight: FontWeight.w800,
  letterSpacing: .5,
  // A fixed line box keeps the measured reserve identical across the test
  // font and the production fallback face.
  height: 1.2,
  // Orbitron has no middle dot; keep the separator in the body face instead
  // of a platform fallback.
  fontFamilyFallback: ['IBM Plex Mono'],
);

const double _siteDepthLabelGap = 4;
const double _siteDepthSegmentHeight = 6;
const double _siteDepthSegmentGap = 4;

/// Measured height of the depth label and its segment row at [textScaler].
/// [availableWidth] is the card's actual text column, so the reserve follows
/// the same width the label must fit instead of a fixed guess.
double _siteDepthReserve(
  TextScaler textScaler,
  TextStyle? baseStyle,
  double availableWidth,
) {
  final painter = TextPainter(
    text: TextSpan(
      text: 'DEPTH 4/4 · MOTHERLODE',
      style: (baseStyle ?? const TextStyle()).merge(_siteDepthLabelStyle),
    ),
    maxLines: 1,
    textDirection: TextDirection.ltr,
    textScaler: textScaler,
  )..layout(maxWidth: math.max(0, availableWidth));
  final height = painter.height;
  painter.dispose();
  return height + _siteDepthLabelGap + _siteDepthSegmentHeight + 4;
}

/// One reused depth readout for both Site Deck card variants: the reached
/// band, the current gate fraction, and a gold last segment for the
/// Motherlode.
class _SiteDepth extends StatelessWidget {
  const _SiteDepth({required this.card});

  final MiningSiteCardView card;

  @override
  Widget build(BuildContext context) {
    final open = card.openBands.clamp(0, MiningBand.values.length);
    if (open == 0) return const SizedBox.shrink();
    final current = MiningBand.values[open - 1];
    final exhausted = card.exhaustedCounts[current]!.clamp(0, 2);
    final fraction = open == MiningBand.values.length ? 1.0 : exhausted / 2;
    return ExcludeSemantics(
      child: Column(
        key: Key('site-card-${card.id.name}-depth'),
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: open == MiningBand.values.length
                ? Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        _siteDepthLabel(card),
                        key: Key('site-card-${card.id.name}-depth-label'),
                        maxLines: 1,
                        style: _siteDepthLabelStyle,
                      ),
                      const SizedBox(width: 3),
                      Icon(
                        Icons.all_inclusive,
                        size: 10,
                        color: MiningTheme.warning,
                      ),
                    ],
                  )
                : Text(
                    _siteDepthLabel(card),
                    key: Key('site-card-${card.id.name}-depth-label'),
                    maxLines: 1,
                    style: _siteDepthLabelStyle,
                  ),
          ),
          const SizedBox(height: _siteDepthLabelGap),
          Row(
            children: [
              for (
                var index = 0;
                index < MiningBand.values.length;
                index++
              ) ...[
                if (index > 0) const SizedBox(width: _siteDepthSegmentGap),
                Expanded(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(3),
                    child: LinearProgressIndicator(
                      key: Key(
                        'site-card-${card.id.name}-depth-segment-$index',
                      ),
                      minHeight: _siteDepthSegmentHeight,
                      value: index < open - 1
                          ? 1
                          : index == open - 1
                          ? fraction
                          : 0,
                      color: index == MiningBand.values.length - 1
                          ? MiningTheme.warning
                          : MiningTheme.accent,
                      backgroundColor: Colors.white24,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}

/// Measured height of the warning row's text at [textScaler], so portrait
/// cards reserve exactly the added row instead of a fixed guess.
double _siteCardWarningTextHeight(TextScaler textScaler, TextStyle? baseStyle) {
  final painter = TextPainter(
    text: TextSpan(
      text: '2 MINES DRY - 2 RIGS IDLE',
      style: (baseStyle ?? const TextStyle()).merge(_siteCardWarningStyle),
    ),
    textDirection: TextDirection.ltr,
    textScaler: textScaler,
  )..layout();
  final height = painter.height;
  painter.dispose();
  return height;
}

/// Added height of [warning] above the landscape card's two-line status.
double _landscapeWarningReserve(
  String warning,
  String status,
  TextScaler textScaler,
  TextStyle? baseStyle,
) {
  if (warning.isEmpty) return 0;
  final base = baseStyle ?? const TextStyle();
  final warningStyle = base.merge(_siteCardWarningStyle);
  final statusStyle = base.merge(
    const TextStyle(
      color: MiningTheme.secondaryText,
      fontSize: 11,
      fontWeight: FontWeight.w700,
    ),
  );
  final statusPainter = TextPainter(
    text: TextSpan(text: status, style: statusStyle),
    maxLines: 2,
    textDirection: TextDirection.ltr,
    textScaler: textScaler,
  )..layout();
  final combinedPainter = TextPainter(
    text: TextSpan(
      children: [
        TextSpan(text: warning, style: warningStyle),
        const TextSpan(text: '\n'),
        TextSpan(text: status, style: statusStyle),
      ],
    ),
    maxLines: 3,
    textDirection: TextDirection.ltr,
    textScaler: textScaler,
  )..layout();
  final reserve = math.max(0.0, combinedPainter.height - statusPainter.height);
  statusPainter.dispose();
  combinedPainter.dispose();
  return reserve;
}

/// One card-label helper owns the `FULL` overlay: a cargo-full operational
/// card reads FULL in portrait semantics, landscape semantics, and the
/// landscape state chip, while chip/border color still comes from
/// `card.state`.
String _siteCardLabel(MiningSiteCardView card) => card.isCargoFull
    ? 'FULL'
    : switch (card.state) {
        MiningSiteCardState.locked =>
          card.stage == MiningSiteStage.surveyed ? 'SURVEYED' : 'PROSPECT',
        MiningSiteCardState.available => 'AVAILABLE',
        MiningSiteCardState.idle => 'IDLE',
        MiningSiteCardState.operational => 'OPERATIONAL',
      };

/// Card semantics: name and state, the time to full while producing, the
/// reached depth, the shared dry/idle warning when one applies, the rig slots
/// in use and whether the site is commissioned.
String _siteCardSemantics(MiningSiteCardView card) {
  final timeToFull = card.timeToFull;
  final warning = _siteCardWarning(card);
  return '${card.name}, ${_siteCardLabel(card)} site'
      '${timeToFull == null ? '' : ', full in ${formatMiningDuration(timeToFull)}'}'
      '${warning.isEmpty ? '' : ', ${warning.toLowerCase()}'}'
      '${_siteDepthSemantics(card)}'
      '${card.isBuilt ? ', ${card.deployedRigs.length} of ${MiningContentRegistry.maxDeployedRigsPerSite} rigs deployed' : ''}'
      '${card.isCommissioned ? ', commissioned' : ''}';
}

/// Sell action for Site Deck chrome. Enabled only by `view.sale.canSell`;
/// carries `view.sale.label` for semantics and shows the projected cash value
/// because the cargo gauge does not render it visibly.
class _SiteDeckSellAction extends StatelessWidget {
  const _SiteDeckSellAction({required this.view, required this.onSellCargo});

  final SiteDeckView view;
  final VoidCallback onSellCargo;

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    excludeSemantics: true,
    button: true,
    enabled: view.sale.canSell,
    onTap: view.sale.canSell ? onSellCargo : null,
    label: view.sale.label,
    child: OutlinedButton(
      key: const Key('site-deck-sell'),
      onPressed: view.sale.canSell ? onSellCargo : null,
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(48, 48),
        padding: const EdgeInsets.symmetric(horizontal: 6),
        foregroundColor: MiningTheme.warning,
        disabledForegroundColor: MiningTheme.mutedText,
        side: BorderSide(color: MiningTheme.warning.withAlpha(160)),
        shape: BeveledRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Image.asset(
                  MiningVisuals.cargoIcon,
                  width: 16,
                  height: 16,
                  errorBuilder: (context, error, stackTrace) => const Icon(
                    Icons.inventory_2_rounded,
                    color: MiningTheme.warning,
                    size: 16,
                  ),
                ),
                const SizedBox(width: 5),
                const Text(
                  'SELL',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w900,
                    letterSpacing: .6,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 2),
            Text(
              '+${formatMiningCash(view.sale.projectedValue)}',
              maxLines: 1,
              style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800),
            ),
          ],
        ),
      ),
    ),
  );
}

class _SiteCard extends StatelessWidget {
  const _SiteCard({
    required this.card,
    required this.onEnter,
    required this.onSurvey,
    required this.onBuild,
  });

  final MiningSiteCardView card;
  final VoidCallback onEnter;
  final VoidCallback onSurvey;
  final VoidCallback onBuild;

  @override
  Widget build(BuildContext context) {
    final silhouette =
        MiningContentRegistry.resourceSilhouettes[card.definition.resource];
    if (!card.isBuilt) {
      return _buildNonBuilt(context, silhouette);
    }
    final stateLabel = _siteCardLabel(card);
    final warning = _siteCardWarning(card);
    final warningTextScaler = MediaQuery.textScalerOf(context);
    final warningBaseStyle = Theme.of(context).textTheme.bodyMedium;
    final artBaseHeight = MediaQuery.sizeOf(context).height < 500
        ? 148.0
        : 196.0;
    final status = card.isCargoFull
        ? 'FULL · ${card.rate.toStringAsFixed(2)}/s · '
              '${formatMiningUnits(card.cargo)} / ${formatMiningUnits(card.capacity)}\n'
              'SELL TO RESUME'
        : !card.isOperational
        ? 'IDLE'
        : '${card.rate.toStringAsFixed(2)}/s  ·  ${formatMiningUnits(card.cargo)} / ${formatMiningUnits(card.capacity)}'
              '${card.timeToFull == null ? '' : '\nFULL IN ${formatMiningDuration(card.timeToFull!).toUpperCase()}'}';
    final warningReserve = _landscapeWarningReserve(
      warning,
      status,
      warningTextScaler,
      warningBaseStyle,
    );
    final depthReserve = card.openBands == 0
        ? 0.0
        : _siteDepthReserve(
            warningTextScaler,
            warningBaseStyle,
            MediaQuery.sizeOf(context).width - 46 - 140,
          );
    final artHeight = artBaseHeight + warningReserve + depthReserve;
    return Semantics(
      container: true,
      label: _siteCardSemantics(card),
      child: Container(
        key: Key('site-card-${card.id.name}'),
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: MiningTheme.panel,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: _borderColor(card.state),
            width: card.isOperational ? 1.5 : 1,
          ),
          boxShadow: const [
            BoxShadow(
              color: Colors.black38,
              blurRadius: 8,
              offset: Offset(0, 4),
            ),
          ],
        ),
        child: SizedBox(
          key: Key('site-card-${card.id.name}-art-frame'),
          height: artHeight,
          child: Stack(
            fit: StackFit.expand,
            children: [
              Image.asset(
                card.cardAsset,
                key: Key('site-card-${card.id.name}-art'),
                fit: BoxFit.cover,
                opacity: card.state == MiningSiteCardState.locked
                    ? const AlwaysStoppedAnimation(0.48)
                    : null,
                errorBuilder: (context, error, stackTrace) => const SizedBox(),
              ),
              const DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: [Colors.transparent, Color(0xE607111E)],
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                  ),
                ),
              ),
              Positioned(
                top: 10,
                right: 10,
                child: _StateChip(label: stateLabel, state: card.state),
              ),
              Positioned(
                top: 12,
                left: 12,
                child: Row(
                  children: [
                    _RigSlotPips(
                      key: Key('site-card-${card.id.name}-rig-pips'),
                      rigs: card.deployedRigs.length,
                    ),
                    if (card.isCommissioned) ...[
                      const SizedBox(width: 8),
                      _CommissionedTag(
                        key: Key('site-card-${card.id.name}-commissioned'),
                      ),
                    ],
                  ],
                ),
              ),
              Positioned(
                left: 12,
                right: 74,
                bottom: 58 + warningReserve + depthReserve,
                child: _landscapeTitle(silhouette),
              ),
              Positioned(
                right: 10,
                bottom: 54 + warningReserve + depthReserve,
                child: MiningCargoGauge(
                  key: Key('site-card-${card.id.name}-cargo-gauge'),
                  cargo: card.cargo,
                  capacity: card.capacity,
                  projectedValue: card.projectedValue,
                  size: 62,
                ),
              ),
              Positioned(
                left: 12,
                right: 10,
                bottom: 8,
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (warning.isNotEmpty)
                            ExcludeSemantics(
                              child: Text(
                                warning,
                                key: Key(
                                  'site-card-${card.id.name}-dry-warning',
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: _siteCardWarningStyle,
                              ),
                            ),
                          Text(
                            status,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: MiningTheme.secondaryText,
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          if (depthReserve > 0) ...[
                            const SizedBox(height: 4),
                            _SiteDepth(card: card),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    SizedBox(
                      width: 132,
                      height: 48,
                      child: OutlinedButton(
                        key: Key('site-card-${card.id.name}-enter'),
                        onPressed: card.canEnter && !card.isBusy
                            ? onEnter
                            : null,
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size(48, 48),
                          foregroundColor: MiningTheme.accent,
                          disabledForegroundColor: MiningTheme.mutedText,
                          side: BorderSide(
                            color: MiningTheme.accent.withAlpha(160),
                          ),
                          shape: BeveledRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ),
                        child: const Icon(Icons.play_arrow_rounded),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _landscapeTitle(ResourceSilhouette? silhouette) => Row(
    children: [
      if (silhouette != null)
        Container(
          width: 38,
          height: 38,
          decoration: BoxDecoration(
            color: silhouette.color.withAlpha(45),
            shape: BoxShape.circle,
            border: Border.all(color: silhouette.color.withAlpha(150)),
          ),
          child: Icon(
            silhouette.icon,
            color: silhouette.color,
            size: 22,
            semanticLabel: silhouette.name,
          ),
        ),
      const SizedBox(width: 9),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              card.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: MiningTheme.primaryText,
                fontSize: 18,
                fontWeight: FontWeight.w900,
              ),
            ),
            Text(
              silhouette?.name.toUpperCase() ?? 'RESOURCE',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: silhouette?.color ?? MiningTheme.secondaryText,
                fontSize: 10,
                fontWeight: FontWeight.w800,
                letterSpacing: 1,
              ),
            ),
          ],
        ),
      ),
    ],
  );

  /// Landscape non-built card: the title and shared step row form one
  /// bottom-aligned column so a reflowed row grows the card instead of
  /// overlapping the title. Built cards keep their fixed-height stack.
  Widget _buildNonBuilt(BuildContext context, ResourceSilhouette? silhouette) {
    final baseHeight = MediaQuery.sizeOf(context).height < 500 ? 148.0 : 128.0;
    return Semantics(
      container: true,
      label: _siteCardSemantics(card),
      child: Container(
        key: Key('site-card-${card.id.name}'),
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: MiningTheme.panel,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: _borderColor(card.state),
            width: card.isOperational ? 1.5 : 1,
          ),
          boxShadow: const [
            BoxShadow(
              color: Colors.black38,
              blurRadius: 8,
              offset: Offset(0, 4),
            ),
          ],
        ),
        child: Stack(
          key: Key('site-card-${card.id.name}-art-frame'),
          children: [
            Positioned.fill(
              child: Image.asset(
                card.cardAsset,
                key: Key('site-card-${card.id.name}-art'),
                fit: BoxFit.cover,
                opacity: card.state == MiningSiteCardState.locked
                    ? const AlwaysStoppedAnimation(0.48)
                    : null,
                errorBuilder: (context, error, stackTrace) => const SizedBox(),
              ),
            ),
            const Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: [Colors.transparent, Color(0xE607111E)],
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                  ),
                ),
              ),
            ),
            ConstrainedBox(
              constraints: BoxConstraints(minHeight: baseHeight),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 12, 10, 8),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  mainAxisAlignment: MainAxisAlignment.end,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _landscapeTitle(silhouette),
                    const SizedBox(height: 6),
                    _SiteStepRow(
                      card: card,
                      onSurvey: onSurvey,
                      onBuild: onBuild,
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  static Color _borderColor(MiningSiteCardState state) {
    switch (state) {
      case MiningSiteCardState.locked:
        return Colors.white24;
      case MiningSiteCardState.available:
        return MiningTheme.warning.withAlpha(150);
      case MiningSiteCardState.idle:
        return Colors.white38;
      case MiningSiteCardState.operational:
        return MiningTheme.accent.withAlpha(180);
    }
  }
}

VoidCallback? _stepAction(
  MiningSiteCardView card, {
  required VoidCallback onSurvey,
  required VoidCallback onBuild,
}) => switch (card.stage) {
  MiningSiteStage.prospect => onSurvey,
  MiningSiteStage.surveyed => onBuild,
  MiningSiteStage.built => null,
};

class _StateChip extends StatelessWidget {
  const _StateChip({required this.label, required this.state});

  final String label;
  final MiningSiteCardState state;

  @override
  Widget build(BuildContext context) {
    final color = _color(state);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 5),
      decoration: BoxDecoration(
        color: color.withAlpha(35),
        borderRadius: BorderRadius.circular(7),
        border: Border.all(color: color.withAlpha(130)),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: color,
          fontSize: 9,
          fontWeight: FontWeight.w900,
          letterSpacing: 0.5,
        ),
      ),
    );
  }

  static Color _color(MiningSiteCardState state) {
    switch (state) {
      case MiningSiteCardState.locked:
        return Colors.white54;
      case MiningSiteCardState.available:
        return MiningTheme.warning;
      case MiningSiteCardState.idle:
        return Colors.white70;
      case MiningSiteCardState.operational:
        return MiningTheme.accent;
    }
  }
}
