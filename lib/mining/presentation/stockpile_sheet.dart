import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:horologium/game/resources/resource_type.dart';
import 'package:horologium/mining/mining_content.dart';
import 'package:horologium/mining/mining_stockpile.dart';
import 'package:horologium/mining/presentation/mining_dashed_border.dart';
import 'package:horologium/mining/presentation/mining_sheet_frame.dart';
import 'package:horologium/mining/presentation/mining_theme.dart';
import 'package:horologium/mining/presentation/mining_visuals.dart';
import 'package:horologium/mining/site_deck_view.dart';

const _headerStyle = TextStyle(
  fontFamily: 'IBM Plex Mono',
  fontSize: 10,
  fontWeight: FontWeight.w700,
  letterSpacing: 1,
  color: Colors.white54,
);

const _heldStyle = TextStyle(
  fontFamily: 'IBM Plex Mono',
  color: Colors.white70,
  fontSize: 12,
  fontWeight: FontWeight.w700,
);

const _keepPillStyle = TextStyle(
  fontFamily: 'IBM Plex Mono',
  color: MiningTheme.accent,
  fontSize: 11,
  fontWeight: FontWeight.w700,
);

final int _maxKeep = kIsWeb
    ? 0x1fffffffffffff
    : int.parse('9223372036854775807');

class StockpileSheet extends StatefulWidget {
  const StockpileSheet({
    super.key,
    required this.view,
    required this.content,
    required this.onSell,
    required this.onSetKeep,
  });

  final StockpileSheetView view;
  final MiningContentRegistry content;
  final VoidCallback onSell;
  final void Function(ResourceType resource, int? keep) onSetKeep;

  @override
  State<StockpileSheet> createState() => _StockpileSheetState();
}

class _StockpileSheetState extends State<StockpileSheet> {
  ResourceType? _openResource;

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    return MiningSheetFrame(
      key: const Key('mining-stockpile-sheet'),
      title: 'Stockpile',
      portraitHeight: (size.height - 190).clamp(120.0, double.infinity),
      icon: const Icon(
        Icons.inventory_2_outlined,
        color: MiningTheme.highlight,
        semanticLabel: 'Keep',
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _sellCard(),
          const SizedBox(height: 12),
          _headers(),
          const SizedBox(height: 6),
          for (final row in widget.view.rows) _row(row),
          if (widget.view.undiscoveredCount > 0) _undiscovered(),
        ],
      ),
    );
  }

  Widget _sellCard() {
    final sale = widget.view.sale;
    final kept = sale.kept.entries.toList(growable: false);
    const icon = Icon(
      Icons.inventory_2_outlined,
      color: MiningTheme.accent,
      size: 22,
      semanticLabel: 'Keep',
    );
    final tiles = SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [for (final entry in kept) _keptTile(entry.key, entry.value)],
      ),
    );
    final pill = _sellPill(sale);
    return Container(
      key: const Key('stockpile-sell-card'),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      decoration: BoxDecoration(
        color: const Color(0xE60E1828),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: MiningTheme.accent.withAlpha(72)),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final inlineWidth =
              22 +
              6 +
              (kept.isEmpty ? 0 : 44) +
              6 +
              _sellPillWidth(context, sale);
          if (constraints.maxWidth >= inlineWidth) {
            return Row(
              children: [
                icon,
                const SizedBox(width: 6),
                Expanded(child: kept.isEmpty ? const SizedBox.shrink() : tiles),
                const SizedBox(width: 6),
                pill,
              ],
            );
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  icon,
                  const SizedBox(width: 6),
                  Expanded(
                    child: Align(alignment: Alignment.centerRight, child: pill),
                  ),
                ],
              ),
              if (kept.isNotEmpty) ...[
                const SizedBox(height: 6),
                SizedBox(height: 44, child: tiles),
              ],
            ],
          );
        },
      ),
    );
  }

  double _sellPillWidth(BuildContext context, MiningSaleAffordance sale) {
    final textWidth = _textWidth(
      context,
      '+${formatMiningCash(sale.projectedValue)}',
      _sellPillTextStyle(sale.canSell),
    );
    return math.max(44.0, textWidth + 16 + 5 + 26);
  }

  double _textWidth(BuildContext context, String text, TextStyle style) {
    var effectiveStyle = DefaultTextStyle.of(context).style.merge(style);
    if (MediaQuery.boldTextOf(context)) {
      effectiveStyle = effectiveStyle.merge(
        const TextStyle(fontWeight: FontWeight.bold),
      );
    }
    effectiveStyle = effectiveStyle.merge(
      TextStyle(
        letterSpacing: MediaQuery.maybeLetterSpacingOverrideOf(context),
        wordSpacing: MediaQuery.maybeWordSpacingOverrideOf(context),
      ),
    );
    final painter = TextPainter(
      text: TextSpan(text: text, style: effectiveStyle),
      maxLines: 1,
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
    )..layout();
    final width = painter.width;
    painter.dispose();
    return width;
  }

  TextStyle _sellPillTextStyle(bool canSell) => TextStyle(
    fontFamily: 'Orbitron',
    fontSize: 14,
    fontWeight: FontWeight.w900,
    color: canSell
        ? const Color(0xFF04121A)
        : const Color(0xFF04121A).withAlpha(120),
  );

  Widget _keptTile(ResourceType resource, int units) {
    final name = MiningContentRegistry.resourceSilhouettes[resource]!.name;
    final message = '$name +${formatMiningCash(units)}';
    return Tooltip(
      triggerMode: TooltipTriggerMode.tap,
      message: message,
      child: Container(
        key: Key('stockpile-kept-${resource.name}'),
        width: 44,
        height: 44,
        color: Colors.transparent,
        alignment: Alignment.center,
        child: Container(
          width: 30,
          height: 30,
          decoration: BoxDecoration(
            color: MiningTheme.warning.withAlpha(24),
            shape: BoxShape.circle,
            border: Border.all(color: MiningTheme.warning.withAlpha(110)),
          ),
          alignment: Alignment.center,
          child: MiningResourceIcon(
            resource: resource,
            content: widget.content,
            size: 20,
          ),
        ),
      ),
    );
  }

  Widget _sellPill(MiningSaleAffordance sale) {
    return Tooltip(
      message: 'Sell',
      child: Semantics(
        container: true,
        excludeSemantics: true,
        button: true,
        enabled: sale.canSell,
        onTap: sale.canSell ? widget.onSell : null,
        label: sale.label,
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            key: const Key('stockpile-sell'),
            onTap: sale.canSell ? widget.onSell : null,
            borderRadius: BorderRadius.circular(22),
            child: Container(
              constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
              padding: const EdgeInsets.symmetric(horizontal: 12),
              decoration: BoxDecoration(
                color: sale.canSell
                    ? MiningTheme.warning
                    : MiningTheme.warning.withAlpha(48),
                borderRadius: BorderRadius.circular(22),
                border: Border.all(color: MiningTheme.warning.withAlpha(200)),
              ),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Image.asset(
                      MiningVisuals.cashIcon,
                      width: 16,
                      height: 16,
                      semanticLabel: 'Cash',
                      errorBuilder: (_, _, _) => const Icon(
                        Icons.monetization_on_rounded,
                        size: 16,
                        color: Color(0xFF04121A),
                        semanticLabel: 'Cash',
                      ),
                    ),
                    const SizedBox(width: 5),
                    Text(
                      '+${formatMiningCash(sale.projectedValue)}',
                      style: _sellPillTextStyle(sale.canSell),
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

  Widget _headers() => Row(
    children: [
      const Expanded(child: Text('HELD', style: _headerStyle)),
      const SizedBox(width: 8),
      const Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('KEEP', style: _headerStyle),
          SizedBox(width: 4),
          Icon(
            Icons.inventory_2_outlined,
            size: 14,
            color: Colors.white54,
            semanticLabel: 'Keep',
          ),
        ],
      ),
    ],
  );

  Widget _row(StockpileRowView row) {
    final open = _openResource == row.resource;
    final keepLabel = row.keep == null ? 'ALL' : formatMiningCash(row.keep!);
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      decoration: BoxDecoration(
        color: open ? const Color(0xD90E1828) : const Color(0x990E1828),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: open
              ? MiningTheme.highlight.withAlpha(140)
              : MiningTheme.accent.withAlpha(54),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Material(
            color: Colors.transparent,
            child: InkWell(
              key: Key('stockpile-row-${row.resource.name}'),
              borderRadius: BorderRadius.circular(14),
              onTap: () => setState(() {
                _openResource = open ? null : row.resource;
              }),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 48),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 6,
                  ),
                  child: Row(
                    children: [
                      MiningResourceIcon(
                        key: Key('stockpile-resource-${row.resource.name}'),
                        resource: row.resource,
                        content: widget.content,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    row.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 14,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                                if (open) _priceChip(row),
                              ],
                            ),
                            const SizedBox(height: 5),
                            _heldBarKeep(row, keepLabel),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          if (open) _editor(row),
        ],
      ),
    );
  }

  Widget _heldBarKeep(StockpileRowView row, String keepLabel) {
    final heldLabel = formatMiningCash(row.held);
    return LayoutBuilder(
      builder: (context, constraints) {
        final heldWidth = _textWidth(context, heldLabel, _heldStyle);
        final keepWidth = _textWidth(context, keepLabel, _keepPillStyle) + 16;
        const gap = 8.0;
        const minimumBarWidth = 24.0;
        final inlineWidth = heldWidth + gap + minimumBarWidth + gap + keepWidth;
        if (constraints.maxWidth >= inlineWidth) {
          return Row(
            children: [
              _heldText(row, heldLabel),
              const SizedBox(width: gap),
              Expanded(child: _bar(row)),
              const SizedBox(width: gap),
              _keepPill(row, keepLabel),
            ],
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Align(
              alignment: Alignment.centerLeft,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _heldText(row, heldLabel),
                    const SizedBox(width: gap),
                    _keepPill(row, keepLabel),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 5),
            _bar(row),
          ],
        );
      },
    );
  }

  Widget _heldText(StockpileRowView row, String heldLabel) => Text(
    heldLabel,
    key: Key('stockpile-held-${row.resource.name}'),
    style: _heldStyle,
  );

  Widget _keepPill(StockpileRowView row, String keepLabel) => Container(
    key: Key('stockpile-keep-pill-${row.resource.name}'),
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
    decoration: BoxDecoration(
      color: MiningTheme.accent.withAlpha(22),
      borderRadius: BorderRadius.circular(10),
      border: Border.all(color: MiningTheme.accent.withAlpha(110)),
    ),
    child: Text(keepLabel, style: _keepPillStyle),
  );

  Widget _priceChip(StockpileRowView row) {
    final price = '+${formatMiningUnits(row.unitPrice, hpPrecision: true)}';
    return Semantics(
      label: '${row.name} price $price',
      excludeSemantics: true,
      child: Container(
        key: Key('stockpile-price-${row.resource.name}'),
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(
          color: MiningTheme.warning.withAlpha(24),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: MiningTheme.warning.withAlpha(90)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Image.asset(
              MiningVisuals.cashIcon,
              width: 12,
              height: 12,
              semanticLabel: 'Coin',
              errorBuilder: (_, _, _) => const Icon(
                Icons.monetization_on_rounded,
                size: 12,
                color: MiningTheme.warning,
                semanticLabel: 'Coin',
              ),
            ),
            const SizedBox(width: 3),
            Text(
              price,
              style: const TextStyle(
                fontFamily: 'IBM Plex Mono',
                color: MiningTheme.warning,
                fontSize: 11,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _bar(StockpileRowView row) => SizedBox(
    key: Key('stockpile-bar-${row.resource.name}'),
    height: 6,
    child: DecoratedBox(
      decoration: BoxDecoration(
        color: Colors.white12,
        borderRadius: BorderRadius.circular(4),
      ),
      child: FractionallySizedBox(
        alignment: Alignment.centerLeft,
        widthFactor: row.barFraction,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: MiningTheme.accent,
            borderRadius: BorderRadius.circular(4),
          ),
        ),
      ),
    ),
  );

  Widget _editor(StockpileRowView row) {
    final name = row.resource.name;
    final exact = row.keep == null ? 'ALL' : groupMiningThousands(row.keep!);
    final busy = widget.view.isBusy;
    final keep = row.keep;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 0, 8, 4),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              Semantics(
                key: Key('stockpile-keep-threshold-$name'),
                label: exact,
                excludeSemantics: true,
                child: Text(
                  exact,
                  style: const TextStyle(
                    fontFamily: 'IBM Plex Mono',
                    color: Colors.white,
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
        ),
        Wrap(
          spacing: 3,
          runSpacing: 3,
          alignment: WrapAlignment.spaceBetween,
          children: [
            _editorButton(
              key: Key('stockpile-keep-down-$name'),
              label: '−',
              semanticLabel: 'Decrease keep',
              onPressed: busy || keep == 0
                  ? null
                  : () => widget.onSetKeep(
                      row.resource,
                      keep == null
                          ? (row.held ~/ 100) * 100
                          : math.max(0, keep - 100),
                    ),
            ),
            _editorButton(
              key: Key('stockpile-keep-0-$name'),
              label: '0',
              onPressed: busy ? null : () => widget.onSetKeep(row.resource, 0),
            ),
            _editorButton(
              key: Key('stockpile-keep-500-$name'),
              label: '500',
              onPressed: busy
                  ? null
                  : () => widget.onSetKeep(row.resource, 500),
            ),
            _editorButton(
              key: Key('stockpile-keep-1k-$name'),
              label: '1K',
              onPressed: busy
                  ? null
                  : () => widget.onSetKeep(row.resource, 1000),
            ),
            _editorButton(
              key: Key('stockpile-keep-5k-$name'),
              label: '5K',
              onPressed: busy
                  ? null
                  : () => widget.onSetKeep(row.resource, 5000),
            ),
            _editorButton(
              key: Key('stockpile-keep-all-$name'),
              label: 'ALL',
              onPressed: busy
                  ? null
                  : () => widget.onSetKeep(row.resource, null),
            ),
            _editorButton(
              key: Key('stockpile-keep-up-$name'),
              label: '+',
              semanticLabel: 'Increase keep',
              onPressed: busy || keep == null || keep > _maxKeep - 100
                  ? null
                  : () => widget.onSetKeep(row.resource, keep + 100),
            ),
          ],
        ),
        const SizedBox(height: 6),
      ],
    );
  }

  Widget _editorButton({
    required Key key,
    required String label,
    String? semanticLabel,
    required VoidCallback? onPressed,
  }) {
    return SizedBox(
      width: 44,
      height: 44,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          key: key,
          onTap: onPressed,
          borderRadius: BorderRadius.circular(10),
          child: Ink(
            decoration: BoxDecoration(
              color: onPressed == null
                  ? Colors.white10
                  : MiningTheme.accent.withAlpha(26),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: onPressed == null
                    ? Colors.white12
                    : MiningTheme.accent.withAlpha(110),
              ),
            ),
            child: Center(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 3),
                  child: Text(
                    label,
                    semanticsLabel: semanticLabel,
                    style: TextStyle(
                      fontFamily: 'IBM Plex Mono',
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: onPressed == null ? Colors.white30 : Colors.white,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _undiscovered() {
    return CustomPaint(
      key: const Key('stockpile-undiscovered'),
      foregroundPainter: const MiningDashedRoundedBorderPainter(
        color: Colors.white24,
        radius: 12,
      ),
      child: Container(
        height: 44,
        alignment: Alignment.center,
        child: Text(
          '? +${widget.view.undiscoveredCount}',
          style: const TextStyle(
            fontFamily: 'IBM Plex Mono',
            color: Colors.white38,
            fontSize: 12,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    );
  }
}
