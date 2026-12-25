import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:horologium/mining/mining_content.dart';
import 'package:horologium/mining/mining_state.dart';
import 'package:horologium/mining/presentation/mining_action_pill.dart';
import 'package:horologium/mining/presentation/mining_hud.dart';
import 'package:horologium/mining/presentation/mining_theme.dart';
import 'package:horologium/mining/presentation/mining_visuals.dart';
import 'package:horologium/mining/site_deck_view.dart';
import 'package:horologium/mining/world_map_layout.dart';

/// Yield chip for a site card or the site sheet: `?` before the survey
/// reveals the rate, then the per-second yield. [reservedWidth] reports the
/// width the chip needs so a host row can reflow before its text scales.
class MiningSiteYieldChip extends StatelessWidget {
  const MiningSiteYieldChip({super.key, required this.card});

  final MiningSiteCardView card;

  /// The width the chip reserves at [context]'s text scale.
  static double reservedWidth(BuildContext context, MiningSiteCardView card) =>
      _chipWidth(context, _yieldText(card));

  static String _yieldText(MiningSiteCardView card) {
    final yieldValue = card.revealedYield?.toStringAsFixed(2);
    return yieldValue == null ? '?' : '$yieldValue/s';
  }

  @override
  Widget build(BuildContext context) {
    final silhouette =
        MiningContentRegistry.resourceSilhouettes[card.definition.resource];
    final resourceName = silhouette?.name ?? 'Resource';
    final yieldValue = card.revealedYield?.toStringAsFixed(2);
    return MiningTapChip(
      key: Key('site-card-${card.id.name}-yield'),
      tooltip: yieldValue == null
          ? 'Survey to reveal the yield'
          : 'Yield $yieldValue $resourceName per second',
      borderColor: MiningTheme.accent,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(
            Icons.speed_rounded,
            size: _chipIconSize,
            color: MiningTheme.accent,
          ),
          const SizedBox(width: _chipIconGap),
          Text(
            _yieldText(card),
            maxLines: 1,
            style: _chipTextStyle.copyWith(color: MiningTheme.accent),
          ),
        ],
      ),
    );
  }
}

/// Sale chip for a site card or the site sheet: the unit sale value with its
/// cash icon. [reservedWidth] reports the width the chip needs so a host row
/// can reflow before its text scales.
class MiningSiteSaleChip extends StatelessWidget {
  const MiningSiteSaleChip({super.key, required this.card});

  final MiningSiteCardView card;

  /// The width the chip reserves at [context]'s text scale.
  static double reservedWidth(BuildContext context, MiningSiteCardView card) =>
      _chipWidth(context, _saleText(card));

  static String _saleText(MiningSiteCardView card) =>
      '+${formatMiningUnits(card.unitSaleValue, hpPrecision: true)}';

  @override
  Widget build(BuildContext context) {
    final saleValue = formatMiningUnits(card.unitSaleValue, hpPrecision: true);
    return MiningTapChip(
      key: Key('site-card-${card.id.name}-sale'),
      tooltip: 'Sells for $saleValue cash each',
      borderColor: MiningTheme.warning,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Image.asset(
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
          const SizedBox(width: _chipIconGap),
          Text(
            _saleText(card),
            maxLines: 1,
            style: _chipTextStyle.copyWith(color: MiningTheme.warning),
          ),
        ],
      ),
    );
  }
}

const double _chipIconSize = 14.0;
const double _chipIconGap = 4.0;
const TextStyle _chipTextStyle = TextStyle(
  fontSize: 11,
  fontWeight: FontWeight.w800,
);

double _chipWidth(BuildContext context, String text) =>
    MiningTapChip.horizontalPadding * 2 +
    _chipIconSize +
    _chipIconGap +
    MiningTapChip.borderWidth * 2 +
    _measureTextWidth(context, text, _chipTextStyle);

/// Cargo progress bar with its percent or time-to-full readout, shared by the
/// built Site Deck card and the site sheet.
class MiningSiteCargoBar extends StatelessWidget {
  const MiningSiteCargoBar({super.key, required this.card});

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

/// The one compact Survey/Build step pill for a site card or the site sheet,
/// including the shipped double-tap guard: it arms only when the same site
/// goes from prospect to surveyed and clears when the site changes or the
/// window ends. [reservedWidth] reports the width the pill needs so the Site
/// Deck row can reflow before the price ellipsizes.
class MiningSiteStepPill extends StatefulWidget {
  const MiningSiteStepPill({
    super.key,
    required this.card,
    required this.onSurvey,
    required this.onBuild,
    this.compact = false,
  });

  final MiningSiteCardView card;
  final VoidCallback onSurvey;
  final VoidCallback onBuild;

  /// Tighter icons, gap and text for hosts that need the pill narrower —
  /// the world map sheet opts in. The component, semantics, 44dp target
  /// and the double-tap guard are identical either way.
  final bool compact;

  static const _pillForeground = Color(0xFF04121A);
  // Reserves a readable pill for long prerequisite names that ellipsize.
  static const _minPillWidth = 88.0;
  static const _iconSize = 15.0;
  static const _iconGap = 4.0;
  static const _compactIconSize = 12.0;
  static const _compactIconGap = 2.0;

  /// The width the pill reserves at [context]'s text scale, measured with the
  /// same text and icon run the pill paints.
  static double reservedWidth(BuildContext context, MiningSiteCardView card) {
    final content = _StepPillContent.of(card);
    return _width(context, content, blockedFloor: true);
  }

  /// The width the pill paints at [context]'s text scale with nothing
  /// constraining it. Unlike [reservedWidth], which floors site-blocked
  /// pills at [_minPillWidth], this measures the real prerequisite name —
  /// hosts that reflow on the pill's true need use it instead. [compact]
  /// must match the pill's own flag so the measurement cannot drift.
  static double naturalWidth(
    BuildContext context,
    MiningSiteCardView card, {
    bool compact = false,
  }) => _width(
    context,
    _StepPillContent.of(card, compact: compact),
    blockedFloor: false,
    compact: compact,
  );

  static double _width(
    BuildContext context,
    _StepPillContent content, {
    required bool blockedFloor,
    bool compact = false,
  }) {
    final textStyle =
        (compact
                ? MiningActionPill.compactTextStyle
                : MiningActionPill.textStyle)
            .copyWith(color: content.foreground);
    final measured =
        (content.blockedBySite && blockedFloor
            ? _minPillWidth
            : (compact
                          ? MiningActionPill.compactHorizontalPadding
                          : MiningActionPill.horizontalPadding) *
                      2 +
                  content.iconsWidth +
                  (compact
                      ? MiningActionPill.compactIconTextGap
                      : MiningActionPill.iconTextGap) +
                  _measureTextWidth(context, content.text, textStyle)) +
        MiningActionPill.borderWidth * 2;
    // The compact pill keeps a 44dp target even for a short price, matching
    // MiningActionPill's compact minimum width.
    return compact ? math.max(44, measured) : measured;
  }

  @override
  State<MiningSiteStepPill> createState() => _MiningSiteStepPillState();
}

class _MiningSiteStepPillState extends State<MiningSiteStepPill> {
  Timer? _buildTapTimer;
  var _ignoreBuildTaps = false;

  @override
  void didUpdateWidget(MiningSiteStepPill oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.card.id != widget.card.id) {
      // The guard belongs to one site: a different site takes over the pill
      // with a clean slate.
      _buildTapTimer?.cancel();
      _ignoreBuildTaps = false;
      return;
    }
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
    final content = _StepPillContent.of(card, compact: widget.compact);
    final isSurvey = card.stage == MiningSiteStage.prospect;
    final ignoreBuildTap =
        card.stage == MiningSiteStage.surveyed && _ignoreBuildTaps;
    final canTapStep = card.canStep && !ignoreBuildTap;
    final action = canTapStep
        ? _stepAction(card, onSurvey: widget.onSurvey, onBuild: widget.onBuild)
        : null;
    final iconSize = widget.compact
        ? MiningSiteStepPill._compactIconSize
        : MiningSiteStepPill._iconSize;
    final iconGap = widget.compact
        ? MiningSiteStepPill._compactIconGap
        : MiningSiteStepPill._iconGap;
    final pillIcons = <Widget>[
      for (var index = 0; index < content.icons.length; index++) ...[
        if (index > 0) SizedBox(width: iconGap),
        Icon(content.icons[index], size: iconSize, color: content.foreground),
      ],
    ];
    return MiningActionPill(
      buttonKey: Key(
        'site-card-${card.id.name}-${isSurvey ? 'survey' : 'build'}',
      ),
      icons: pillIcons,
      text: content.text,
      semanticLabel: content.semanticLabel,
      enabled: card.canStep,
      onTap: action,
      compact: widget.compact,
    );
  }
}

/// Everything the step pill derives from a site card, shared by its build and
/// [MiningSiteStepPill.reservedWidth] so the reflow measurement cannot drift
/// from the painted pill.
class _StepPillContent {
  const _StepPillContent({
    required this.text,
    required this.icons,
    required this.iconsWidth,
    required this.semanticLabel,
    required this.foreground,
    required this.blockedBySite,
  });

  final String text;
  final List<IconData> icons;
  final double iconsWidth;
  final String semanticLabel;
  final Color foreground;
  final bool blockedBySite;

  factory _StepPillContent.of(MiningSiteCardView card, {bool compact = false}) {
    final isSurvey = card.stage == MiningSiteStage.prospect;
    final blockedBySite = card.waitsForSite != null;
    final blockedBySurveying = card.waitsForSurveyingLevel != null;
    final actionLabel = isSurvey ? 'Survey' : 'Build';
    final pillLabel = card.canStep
        ? '$actionLabel for ${formatMiningCash(card.stepCost)}'
        : card.stepBlockedReason ??
              '$actionLabel for ${formatMiningCash(card.stepCost)}';
    // Disabled pills keep the dimmed background but need a light muted
    // foreground to stay legible over the dark card art. The double-tap guard
    // only drops the tap, so styling follows affordability alone.
    final pillForeground = card.canStep
        ? MiningSiteStepPill._pillForeground
        : MiningTheme.secondaryText;
    final String pillText;
    final List<IconData> pillIcons;
    if (blockedBySite) {
      pillText = MiningContentRegistry.stellarMining()
          .site(card.waitsForSite!)
          .name;
      pillIcons = const [Icons.lock_rounded, Icons.handyman_rounded];
    } else if (blockedBySurveying) {
      pillText = 'LV ${card.waitsForSurveyingLevel}';
      pillIcons = const [Icons.lock_rounded, Icons.biotech_rounded];
    } else {
      pillText = formatMiningCompact(card.stepCost);
      pillIcons = [isSurvey ? Icons.radar_rounded : Icons.handyman_rounded];
    }
    final iconSize = compact
        ? MiningSiteStepPill._compactIconSize
        : MiningSiteStepPill._iconSize;
    final iconGap = compact
        ? MiningSiteStepPill._compactIconGap
        : MiningSiteStepPill._iconGap;
    return _StepPillContent(
      text: pillText,
      icons: pillIcons,
      iconsWidth: pillIcons.length > 1 ? iconSize * 2 + iconGap : iconSize,
      semanticLabel: pillLabel,
      foreground: pillForeground,
      blockedBySite: blockedBySite,
    );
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

/// Measures [text] the way the rendered controls lay it out, so reserved
/// widths use real glyph widths at the ambient text scale.
double _measureTextWidth(
  BuildContext context,
  String text,
  TextStyle style, {
  TextStyle? base,
}) {
  var effective = (base ?? DefaultTextStyle.of(context).style).merge(style);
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

/// Shared non-built card row: yield chip, sale chip and the one compact step
/// pill. Built cards keep their progress bar and play action.
class MiningSiteStepRow extends StatefulWidget {
  const MiningSiteStepRow({
    super.key,
    required this.card,
    required this.onSurvey,
    required this.onBuild,
  });

  final MiningSiteCardView card;
  final VoidCallback onSurvey;
  final VoidCallback onBuild;

  static const _chipGap = 5.0;

  @override
  State<MiningSiteStepRow> createState() => _MiningSiteStepRowState();
}

class _MiningSiteStepRowState extends State<MiningSiteStepRow> {
  // The reflow below swaps the Row and Column roots, which would remount the
  // pill and drop the survey guard armed inside it. The GlobalKey reparents
  // the pill's element — State included — across the swap.
  final GlobalKey _pillKey = GlobalKey();

  @override
  Widget build(BuildContext context) {
    final card = widget.card;
    final yieldChip = MiningSiteYieldChip(card: card);
    final saleChip = MiningSiteSaleChip(card: card);
    final pill = MiningSiteStepPill(
      key: _pillKey,
      card: card,
      onSurvey: widget.onSurvey,
      onBuild: widget.onBuild,
    );
    final stepRowKey = Key('site-card-${card.id.name}-step-row');
    final chipsWidth =
        MiningSiteYieldChip.reservedWidth(context, card) +
        MiningSiteStepRow._chipGap +
        MiningSiteSaleChip.reservedWidth(context, card);
    final pillReservedWidth = MiningSiteStepPill.reservedWidth(context, card);
    return LayoutBuilder(
      builder: (context, constraints) {
        final reflow =
            constraints.hasBoundedWidth &&
            chipsWidth + MiningSiteStepRow._chipGap + pillReservedWidth >
                constraints.maxWidth;
        if (reflow) {
          return Column(
            key: stepRowKey,
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                spacing: MiningSiteStepRow._chipGap,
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
            const SizedBox(width: MiningSiteStepRow._chipGap),
            saleChip,
            const SizedBox(width: MiningSiteStepRow._chipGap),
            Flexible(
              child: Align(alignment: Alignment.centerRight, child: pill),
            ),
          ],
        );
      },
    );
  }
}

const double _viewTogglePadding = 10;
const double _viewToggleIconSize = 16;
const double _viewToggleIconGap = 5;
const TextStyle _viewToggleTextStyle = TextStyle(
  color: MiningTheme.accent,
  fontSize: 10,
  fontWeight: FontWeight.w900,
  letterSpacing: .6,
);

/// The one width both Map/Sites toggles take so the header switch keeps a
/// single rectangle when the view changes: the wider 'SITES' label measured
/// at the ambient text scale, plus the toggle's fixed icon, gap, padding and
/// border (a Container folds the border's dimensions into its padding). The
/// label measures against the theme's bodyMedium — the DefaultTextStyle the
/// toggle's own Material installs — so the floor matches what renders even
/// when the caller sits above any Material ancestor.
double miningViewToggleWidth(BuildContext context) =>
    (_viewTogglePadding + MiningActionPill.borderWidth) * 2 +
    _viewToggleIconSize +
    _viewToggleIconGap +
    _measureTextWidth(
      context,
      'SITES',
      _viewToggleTextStyle,
      base: Theme.of(context).textTheme.bodyMedium,
    );

/// The Map/Sites view switch shared by both home headers. It names the view
/// it switches to; [buttonKey] lets each surface key its own instance.
class MiningViewToggle extends StatelessWidget {
  const MiningViewToggle({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.buttonKey,
    this.minWidth,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final Key? buttonKey;

  /// Width floor so both directions of the switch paint the same rectangle;
  /// pass [miningViewToggleWidth].
  final double? minWidth;

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    excludeSemantics: true,
    button: true,
    label: label,
    onTap: onTap,
    child: Material(
      color: Colors.transparent,
      child: InkWell(
        key: buttonKey,
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: Container(
          height: 44,
          constraints: BoxConstraints(minWidth: minWidth ?? 0),
          padding: const EdgeInsets.symmetric(horizontal: _viewTogglePadding),
          decoration: BoxDecoration(
            color: const Color(0xB8060A10),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: MiningTheme.accent.withAlpha(140),
              width: MiningActionPill.borderWidth,
            ),
          ),
          // Only the icon and label scale when the control is
          // width-constrained — the compact header's fixed 80x44 box — so
          // the Material, InkWell and decoration keep the full target.
          // Center keeps the scaled content vertically centred; at natural
          // width the FittedBox is a no-op.
          child: Center(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                    icon,
                    size: _viewToggleIconSize,
                    color: MiningTheme.accent,
                  ),
                  const SizedBox(width: _viewToggleIconGap),
                  Text(
                    label.toUpperCase(),
                    maxLines: 1,
                    style: _viewToggleTextStyle,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

/// The portrait Site Deck header chrome — hero art, cash chip, cargo gauge,
/// planet progress and Sell — shared with the world map screen so switching
/// views never moves it. Place it with `Positioned.fill` inside a [Stack].
/// [mapToggle] is the optional Map/Sites switch: it sits left of Sell, the
/// gauge shrinks to 58dp and the progress row widens to make room.
class SiteDeckPortraitHeader extends StatelessWidget {
  const SiteDeckPortraitHeader({
    super.key,
    required this.view,
    required this.cash,
    required this.onSellCargo,
    this.mapToggle,
  });

  final SiteDeckView view;
  final int cash;
  final VoidCallback onSellCargo;

  /// The Map/Sites switch shown left of Sell; null keeps the Site Deck's
  /// authored geometry on bodies without a map.
  final Widget? mapToggle;

  @override
  Widget build(BuildContext context) {
    final pad = MediaQuery.paddingOf(context);
    return Stack(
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
            size: mapToggle == null ? 80 : 58,
          ),
        ),
        Positioned(
          left: 16,
          right: mapToggle == null ? 104 : 16,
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
              if (mapToggle case final toggle?) ...[
                toggle,
                const SizedBox(width: 6),
              ],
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
      ],
    );
  }
}

/// The landscape Site Deck header row — [MiningHud] with Sell beside it —
/// shared with the world map screen so switching views never moves it.
/// [mapToggle] slots between the planet text and the gauge and shrinks it.
class SiteDeckLandscapeHeader extends StatelessWidget {
  const SiteDeckLandscapeHeader({
    super.key,
    required this.view,
    required this.cash,
    required this.onSellCargo,
    this.mapToggle,
  });

  final SiteDeckView view;
  final int cash;
  final VoidCallback onSellCargo;

  /// The Map/Sites switch inside the HUD; null keeps today's geometry.
  final Widget? mapToggle;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      // The compact form's width ceiling is the world map layout's own
      // compact-landscape threshold: at or below it the HUD switches to
      // its fixed 236dp budget so cash, planet, toggle, cargo and Sell
      // all stay on the row. Widths come from the header's own
      // constraints, which the safe area has already narrowed to the
      // window's safe width.
      final compact = constraints.maxWidth <= worldMapCompactLandscapeMaxWidth;
      return Padding(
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
                mapToggle: mapToggle,
                compact: compact,
              ),
            ),
            SizedBox(width: compact ? 6 : 8),
            if (compact)
              // The button's own 48dp minimum becomes the exact box so its
              // internal FittedBox scales the SELL label and value.
              SizedBox.square(
                dimension: 48,
                child: _SiteDeckSellAction(
                  view: view,
                  onSellCargo: onSellCargo,
                ),
              )
            else
              _SiteDeckSellAction(view: view, onSellCargo: onSellCargo),
          ],
        ),
      );
    },
  );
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
            // The pips keep their authored 26dp width until the column
            // squeezes them — same scale-down the planet name gets.
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Row(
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
            ),
          ],
        ),
      ),
    ],
  );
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
