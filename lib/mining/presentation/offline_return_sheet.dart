import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:horologium/game/resources/resource_type.dart';
import 'package:horologium/mining/mining_content.dart';
import 'package:horologium/mining/mining_simulation.dart';
import 'package:horologium/mining/mining_state.dart';
import 'package:horologium/mining/mining_stockpile.dart';
import 'package:horologium/mining/presentation/mining_hex.dart';
import 'package:horologium/mining/presentation/mining_hud.dart';
import 'package:horologium/mining/presentation/mining_theme.dart';
import 'package:horologium/mining/presentation/mining_visuals.dart';
import 'package:horologium/mining/site_deck_view.dart';

class OfflineReturnSheet extends StatelessWidget {
  const OfflineReturnSheet({
    super.key,
    required this.summary,
    required this.content,
    required this.state,
    this.liveState,
    required this.onSellCargo,
  });

  final OfflineProductionSummary summary;
  final MiningContentRegistry content;

  /// The opening state the away report is fixed to.
  final MiningSave state;

  /// Live display state for the Sell footer; null keeps [state].
  final ValueListenable<MiningSave>? liveState;
  final VoidCallback onSellCargo;

  @override
  Widget build(BuildContext context) => Material(
    key: const Key('offline-return-sheet'),
    color: const Color(0xFF060A10),
    child: LayoutBuilder(
      builder: (context, constraints) {
        final landscape = constraints.maxWidth > constraints.maxHeight;
        final pad = MediaQuery.paddingOf(context);
        // Portrait reports start below the pinned cash chip so nothing can
        // scroll underneath it. The same amount is removed from the scroll's
        // inner top padding, keeping the initial composition in place.
        final reportViewportTop = 54 + pad.top + MiningCashChip.height + 12;
        final needs = _sitesNeedingYou(summary, content, state);
        return Stack(
          children: [
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              height: landscape ? constraints.maxHeight : 400,
              child: Image.asset(
                MiningVisuals.offlineHero,
                key: const Key('offline-return-hero'),
                fit: BoxFit.cover,
                alignment: landscape
                    ? const Alignment(-.24, -.08)
                    : const Alignment(.12, -.08),
                semanticLabel: 'Mining fleet returning from offline work',
                errorBuilder: (_, _, _) =>
                    const ColoredBox(color: MiningTheme.hudPanel),
              ),
            ),
            Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: landscape
                        ? Alignment.centerLeft
                        : Alignment.topCenter,
                    end: landscape
                        ? Alignment.centerRight
                        : Alignment.bottomCenter,
                    colors: landscape
                        ? const [
                            Color(0xB8060A10),
                            Color(0x2E060A10),
                            Color(0x99060A10),
                            Color(0xE6060A10),
                          ]
                        : const [
                            Color(0x80060A10),
                            Color(0x1A060A10),
                            Color(0xDB060A10),
                            Color(0xFF060A10),
                            Color(0xFF060A10),
                          ],
                    stops: landscape
                        ? const [0, .2, .4, .56]
                        : [
                            0,
                            (160 / constraints.maxHeight).clamp(0, 1),
                            (328 / constraints.maxHeight).clamp(0, 1),
                            (400 / constraints.maxHeight).clamp(0, 1),
                            1,
                          ],
                  ),
                ),
              ),
            ),
            if (landscape) ...[
              Positioned(
                left: 16 + pad.left,
                bottom: 20 + pad.bottom,
                width: constraints.maxWidth * .46 - 32 - pad.left,
                child: _summaryHeading(compact: true),
              ),
              Positioned(
                top: 0,
                right: 0,
                bottom: 0,
                width: constraints.maxWidth * 470 / 874,
                child: Container(
                  padding: EdgeInsets.fromLTRB(
                    16,
                    52 + pad.top,
                    16 + pad.right,
                    16 + pad.bottom,
                  ),
                  decoration: const BoxDecoration(
                    color: Color(0xF50E1828),
                    border: Border(left: BorderSide(color: Color(0x6653D4E8))),
                  ),
                  child: Column(
                    children: [
                      Expanded(
                        child: SingleChildScrollView(
                          child: _reports(needs, framed: false),
                        ),
                      ),
                      const SizedBox(height: 8),
                      _nextAction(needs),
                      const SizedBox(height: 10),
                      _continueAction(context),
                    ],
                  ),
                ),
              ),
            ] else ...[
              Positioned(
                top: reportViewportTop,
                left: 0,
                right: 0,
                bottom: 0,
                child: Column(
                  children: [
                    Expanded(
                      child: SingleChildScrollView(
                        key: const Key('offline-return-scroll'),
                        padding: EdgeInsets.fromLTRB(
                          14,
                          (constraints.maxHeight * .286).clamp(140, 250) +
                              pad.top -
                              reportViewportTop,
                          14,
                          12,
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            _summaryHeading(compact: false),
                            const SizedBox(height: 46),
                            _reports(needs),
                          ],
                        ),
                      ),
                    ),
                    Container(
                      key: const Key('offline-return-footer'),
                      width: double.infinity,
                      padding: EdgeInsets.fromLTRB(14, 14, 14, 32 + pad.bottom),
                      decoration: const BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [Color(0x00060A10), Color(0xFF060A10)],
                          stops: [0, .28],
                        ),
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          _nextAction(needs),
                          const SizedBox(height: 18),
                          _continueAction(context),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
            Positioned(
              top: (landscape ? 52 : 54) + pad.top,
              left: pad.left,
              child: MiningCashChip(cash: state.cash, compact: landscape),
            ),
          ],
        );
      },
    ),
  );

  Widget _summaryHeading({required bool compact}) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
        decoration: BoxDecoration(
          color: const Color(0xCC060A10),
          borderRadius: BorderRadius.circular(22),
          border: Border.all(color: MiningTheme.highlight.withAlpha(128)),
        ),
        child: const Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.circle, size: 8, color: MiningTheme.highlight),
            SizedBox(width: 9),
            Text(
              'FLEET RETURNED',
              style: TextStyle(
                fontFamily: 'Orbitron',
                color: MiningTheme.highlight,
                fontSize: 11,
                fontWeight: FontWeight.w700,
                letterSpacing: 1.2,
              ),
            ),
          ],
        ),
      ),
      const SizedBox(height: 10),
      Text(
        '${summary.totalProduced > 0 ? 'Credited' : 'Away'}\n'
        '${formatMiningDuration(summary.elapsedUsed)}',
        style: TextStyle(
          color: Colors.white,
          fontSize: compact ? 26 : 30,
          height: 1.08,
          fontWeight: FontWeight.w700,
        ),
      ),
      if (summary.wasOfflineCapped) ...[
        const SizedBox(height: 10),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Image.asset(
              MiningVisuals.logisticsIcon,
              width: 17,
              height: 17,
              errorBuilder: (_, _, _) => const Icon(
                Icons.inventory_2,
                size: 17,
                color: MiningTheme.gate,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'Capped at '
                '${formatMiningDuration(MiningContentRegistry.offlineAccrualCap)} per window.',
                key: const Key('offline-return-cap'),
                style: const TextStyle(
                  fontFamily: 'IBM Plex Mono',
                  color: MiningTheme.gate,
                  fontSize: 11,
                  height: 1.4,
                ),
              ),
            ),
          ],
        ),
      ],
    ],
  );

  Widget _nextAction(List<_SiteNeed> needs) => Align(
    alignment: Alignment.centerLeft,
    child: Text(
      needs.any((need) => need.idleRigs > 0)
          ? 'Next: move idle rigs to a working mine, then sell.'
          : 'Next: sell cargo, or fill a free cell.',
      key: const Key('offline-return-next-action'),
      style: const TextStyle(
        fontFamily: 'IBM Plex Mono',
        color: Colors.white60,
        fontSize: 11,
      ),
    ),
  );

  Widget _continueAction(BuildContext context) {
    final liveState = this.liveState;
    if (liveState == null) return _continueActionFor(context, state);
    return ValueListenableBuilder<MiningSave>(
      valueListenable: liveState,
      builder: (context, live, _) => _continueActionFor(context, live),
    );
  }

  Widget _continueActionFor(BuildContext context, MiningSave liveState) {
    final sale = MiningSaleAffordance.from(
      isBusy: false,
      plan: MiningSalePlan.of(content, liveState),
    );
    void sellAll() {
      // Expose the shell before the sale reports: this sheet may sit over a
      // preexisting Technology/Settings sheet, and a single pop() would
      // leave that sheet's route hiding the shell's result message.
      Navigator.of(context).popUntil((route) => route is! PopupRoute);
      onSellCargo();
    }

    return Row(
      children: [
        Expanded(
          child: SizedBox(
            height: MediaQuery.orientationOf(context) == Orientation.landscape
                ? 52
                : 56,
            child: Semantics(
              container: true,
              excludeSemantics: true,
              button: true,
              enabled: sale.canSell,
              onTap: sale.canSell ? sellAll : null,
              label: sale.label,
              child: OutlinedButton(
                key: const Key('offline-return-sell-all'),
                onPressed: sale.canSell ? sellAll : null,
                style: OutlinedButton.styleFrom(
                  foregroundColor: MiningTheme.highlight,
                  backgroundColor: MiningTheme.highlight.withAlpha(36),
                  side: const BorderSide(
                    color: MiningTheme.highlight,
                    width: 1.5,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                  ),
                ),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    'SELL ALL · +${formatMiningCash(sale.projectedValue)}',
                    maxLines: 1,
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: 10),
        SizedBox(
          width: MediaQuery.orientationOf(context) == Orientation.landscape
              ? 52
              : 56,
          height: MediaQuery.orientationOf(context) == Orientation.landscape
              ? 58
              : 62,
          child: MiningHex(
            fill: MiningTheme.highlight,
            border: MiningTheme.highlight,
            semanticLabel: 'Continue mining',
            onTap: () => Navigator.of(context).pop(),
            child: const Icon(
              Icons.play_arrow,
              size: 28,
              color: Color(0xFF04121A),
            ),
          ),
        ),
      ],
    );
  }

  Widget _reports(List<_SiteNeed> needs, {bool framed = true}) {
    return Column(
      children: [
        for (final entry in summary.productionByPlanet.entries)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: _planetSection(entry.key, entry.value, framed: framed),
          ),
        if (needs.isNotEmpty) _needsYou(needs),
      ],
    );
  }

  /// Whether any unlocked site came back needing the player. The shell shows
  /// the sheet for a return that produced nothing only when this holds.
  static bool needsAttention({
    required OfflineProductionSummary summary,
    required MiningContentRegistry content,
    required MiningSave state,
  }) => _sitesNeedingYou(summary, content, state).isNotEmpty;

  /// Every unlocked site that came back with idle rigs, dry mines or a band
  /// that opened while away, read from the post-accrual state.
  static List<_SiteNeed> _sitesNeedingYou(
    OfflineProductionSummary summary,
    MiningContentRegistry content,
    MiningSave state,
  ) {
    final needs = <_SiteNeed>[];
    for (final planet in content.planets.entries) {
      if (!state.unlockedPlanetIds.contains(planet.key)) continue;
      for (final site in planet.value.sites) {
        final progress = state.sites[site.id]!;
        if (!progress.unlocked) continue;
        final need = _SiteNeed.of(
          site: site,
          metrics: SiteMetrics.of(
            content: content,
            site: site,
            progress: progress,
            technology: state.technology,
          ),
          opened: summary.openedBands[site.id],
        );
        if (need != null) needs.add(need);
      }
    }
    return needs;
  }

  Widget _needsYou(List<_SiteNeed> needs) => Container(
    key: const Key('offline-return-needs-you'),
    width: double.infinity,
    margin: const EdgeInsets.only(bottom: 12),
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(
      color: MiningTheme.warning.withAlpha(20),
      border: Border.all(color: MiningTheme.warning.withAlpha(120)),
      borderRadius: BorderRadius.circular(14),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'NEEDS YOU',
          style: TextStyle(
            fontFamily: 'IBM Plex Mono',
            color: MiningTheme.warning,
            fontSize: 10,
            fontWeight: FontWeight.w700,
            letterSpacing: 1.2,
          ),
        ),
        for (final need in needs)
          Padding(
            key: Key('offline-return-needs-${need.siteId.name}'),
            padding: const EdgeInsets.only(top: 8),
            // The detail drops below the name instead of overflowing when a
            // narrow screen or a large text scale cannot hold both. The full
            // width is what lets spaceBetween push it to the right edge.
            child: SizedBox(
              width: double.infinity,
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 12,
                runSpacing: 2,
                children: [
                  Text(
                    need.name,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  Text(
                    need.detail,
                    style: const TextStyle(
                      fontFamily: 'IBM Plex Mono',
                      color: MiningTheme.warning,
                      fontSize: 11,
                      height: 1.35,
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    ),
  );

  Widget _planetSection(
    MiningPlanetId id,
    Map<ResourceType, double> production, {
    required bool framed,
  }) {
    final planet = content.planet(id);
    final fullOnPlanet = planet.sites
        .where((site) => summary.fullSites.contains(site.id))
        .toList();
    final unlockedSites = planet.sites
        .where((site) => state.sites[site.id]!.unlocked)
        .length;
    return Container(
      key: Key('offline-return-planet-${id.name}'),
      padding: framed ? const EdgeInsets.all(14) : EdgeInsets.zero,
      decoration: framed
          ? BoxDecoration(
              color: const Color(0xE60E1828),
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: MiningTheme.accent.withAlpha(72)),
            )
          : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Image.asset(
                planet.planetAsset,
                width: 30,
                height: 30,
                errorBuilder: (_, _, _) =>
                    const Icon(Icons.public, color: MiningTheme.accent),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  planet.name,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    unlockedSites == planet.sites.length
                        ? '${planet.sites.length} SITES'
                        : '$unlockedSites OF ${planet.sites.length} SITES',
                    style: const TextStyle(
                      fontFamily: 'IBM Plex Mono',
                      color: Colors.white38,
                      fontSize: 10,
                    ),
                  ),
                  Text(
                    formatMiningCash(state.saleValue(content, id)),
                    key: Key('offline-return-sale-${id.name}'),
                    style: const TextStyle(
                      fontFamily: 'IBM Plex Mono',
                      color: MiningTheme.warning,
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 12),
          for (final entry in production.entries.where(
            (entry) => entry.value > 0,
          ))
            Padding(
              padding: const EdgeInsets.only(bottom: 9),
              child: Row(
                children: [
                  _resourceIcon(entry.key),
                  const SizedBox(width: 11),
                  Expanded(
                    child: Text(
                      MiningContentRegistry
                          .resourceSilhouettes[entry.key]!
                          .name,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  Text(
                    '+${formatMiningUnits(entry.value)}',
                    style: const TextStyle(
                      color: MiningTheme.accent,
                      fontSize: 17,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                ],
              ),
            ),
          if (fullOnPlanet.length == planet.sites.length)
            _fullWarning(
              'All ${planet.sites.length} sites full · sell to resume',
            )
          else
            for (final site in fullOnPlanet)
              _fullWarning('Storage full: ${site.name}.'),
        ],
      ),
    );
  }

  Widget _fullWarning(String message) => Container(
    margin: const EdgeInsets.only(top: 3),
    padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
    decoration: BoxDecoration(
      color: MiningTheme.gate.withAlpha(26),
      border: Border.all(color: MiningTheme.gate.withAlpha(102)),
      borderRadius: BorderRadius.circular(12),
    ),
    child: Row(
      children: [
        const Icon(Icons.inventory_2, size: 17, color: MiningTheme.gate),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            message,
            style: const TextStyle(
              fontFamily: 'IBM Plex Mono',
              color: MiningTheme.gate,
              fontSize: 11,
              height: 1.35,
            ),
          ),
        ),
      ],
    ),
  );

  Widget _resourceIcon(ResourceType resource) {
    final silhouette = MiningContentRegistry.resourceSilhouettes[resource]!;
    final icon = Icon(silhouette.icon, color: silhouette.color, size: 26);
    final site = switch (resource) {
      ResourceType.gold => MiningSiteId.landingBasin,
      ResourceType.coal => MiningSiteId.carbonRidge,
      ResourceType.stone => MiningSiteId.graniteCrater,
      ResourceType.waterIce ||
      ResourceType.titaniumOre ||
      ResourceType.helium3 ||
      ResourceType.ironOre ||
      ResourceType.silica ||
      ResourceType.cobaltOre ||
      ResourceType.nickelOre ||
      ResourceType.platinum ||
      ResourceType.iridium ||
      ResourceType.sulfur ||
      ResourceType.cinnabar ||
      ResourceType.osmium => null,
    };
    return SizedBox(
      key: Key('offline-resource-${resource.name}'),
      width: 26,
      height: 26,
      child: site == null
          ? icon
          : Image.asset(
              content.site(site).depositAsset,
              errorBuilder: (_, _, _) => icon,
            ),
    );
  }
}

/// One site's return-sheet entry: its idle rigs, dry mines and newly opened
/// band, pluralized once for the visible copy.
class _SiteNeed {
  const _SiteNeed._(this.siteId, this.name, this.idleRigs, this.detail);

  static _SiteNeed? of({
    required MiningSiteDefinition site,
    required SiteMetrics metrics,
    required MiningBand? opened,
  }) {
    final parts = [
      if (metrics.idleRigCount > 0)
        '${metrics.idleRigCount} '
            '${metrics.idleRigCount == 1 ? 'rig' : 'rigs'} idle',
      if (metrics.dryMineCount > 0)
        '${metrics.dryMineCount} '
            '${metrics.dryMineCount == 1 ? 'mine' : 'mines'} dry',
      if (opened != null) '${opened.label.toLowerCase()} opened',
    ];
    if (parts.isEmpty) return null;
    return _SiteNeed._(
      site.id,
      site.name,
      metrics.idleRigCount,
      parts.join(' · '),
    );
  }

  final MiningSiteId siteId;
  final String name;
  final int idleRigs;
  final String detail;
}
