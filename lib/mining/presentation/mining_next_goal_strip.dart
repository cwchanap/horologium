import 'package:flutter/material.dart';
import 'package:horologium/mining/next_goal_view.dart';
import 'package:horologium/mining/presentation/mining_theme.dart';

/// The strip's three chrome forms: the Site Deck's 76px portrait row, its
/// 48px landscape summary, and the world map's slot, which fills the shared
/// goal/site-sheet rectangle and scales its copy down only when it cannot
/// fit.
enum MiningNextGoalStripLayout { standard, compact, slot }

/// Site Deck strip naming the one next progression goal. It only reports the
/// goal's target through [onSelected]; it never derives goal legality.
class MiningNextGoalStrip extends StatelessWidget {
  const MiningNextGoalStrip({
    super.key,
    required this.goal,
    required this.onSelected,
    this.layout = MiningNextGoalStripLayout.standard,
  });

  final MiningNextGoalView goal;

  /// Null leaves the strip informational: no chevron, button role, or tap.
  final ValueChanged<MiningGoalTarget>? onSelected;

  /// Which chrome form to render; [MiningNextGoalStripLayout.slot] expects a
  /// bounded height — the world map's shared slot supplies it.
  final MiningNextGoalStripLayout layout;

  /// The strip is fixed-height chrome: its text grows up to the largest scale
  /// at which the title and detail lines both fit the 76 px portrait slot.
  /// The semantics label always carries the full copy.
  static const _maxTextScale = 1.3;

  static const _labelStyle = TextStyle(
    color: MiningTheme.accent,
    fontSize: 9,
    fontWeight: FontWeight.w900,
    letterSpacing: 1,
  );
  static const _titleStyle = TextStyle(
    color: MiningTheme.primaryText,
    fontSize: 12,
    fontWeight: FontWeight.w800,
  );

  @override
  Widget build(BuildContext context) => MediaQuery.withClampedTextScaling(
    maxScaleFactor: _maxTextScale,
    child: Builder(builder: _buildStrip),
  );

  Widget _buildStrip(BuildContext context) {
    final select = onSelected;
    final onTap = select != null ? () => select(goal.target) : null;
    final navigable = onTap != null;
    final detailStyle = TextStyle(
      color: goal.sellWouldAfford
          ? MiningTheme.warning
          : MiningTheme.secondaryText,
      fontSize: 11,
      fontWeight: FontWeight.w600,
    );
    final cashLabel = goal.cashLabel;
    final progress = goal.progress;
    final cash = cashLabel == null
        ? null
        : Text(
            cashLabel,
            key: const Key('next-goal-cash'),
            maxLines: 1,
            style: TextStyle(
              color: goal.isReady ? MiningTheme.accent : MiningTheme.warning,
              fontSize: 11,
              fontWeight: FontWeight.w800,
            ),
          );
    // Own suffix, outside the ellipsized sentence: the compact row must never
    // swallow the authored completion reward.
    final rewardLabel = goal.rewardLabel;
    final reward = rewardLabel == null
        ? null
        : Text(
            rewardLabel,
            key: const Key('next-goal-reward'),
            maxLines: 1,
            style: const TextStyle(
              color: MiningTheme.accent,
              fontSize: 11,
              fontWeight: FontWeight.w800,
            ),
          );

    // Landscape keeps the title on its own line and gives the guidance the
    // full width below it; one shared line always elided the instruction.
    // The scale-down keeps both lines inside the fixed 48 px slot at 1.3x.
    final compact = layout == MiningNextGoalStripLayout.compact;
    final body = switch (layout) {
      MiningNextGoalStripLayout.compact => LayoutBuilder(
        builder: (context, constraints) => FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: SizedBox(
            width: constraints.maxWidth,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text.rich(
                        TextSpan(
                          children: [
                            const TextSpan(
                              text: 'NEXT GOAL  ',
                              style: _labelStyle,
                            ),
                            TextSpan(text: goal.title, style: _titleStyle),
                          ],
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (reward != null) ...[const SizedBox(width: 6), reward],
                    if (cash != null) ...[const SizedBox(width: 6), cash],
                  ],
                ),
                Text(
                  goal.detail,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: detailStyle,
                ),
              ],
            ),
          ),
        ),
      ),
      MiningNextGoalStripLayout.slot => LayoutBuilder(
        builder: (context, constraints) => FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          // The column keeps the slot's width so the detail wraps to its
          // two lines at the ambient scale; FittedBox then only engages
          // for genuine vertical overflow — its unbounded child layout is
          // what kept maxLines from ever wrapping before.
          child: SizedBox(
            width: constraints.maxWidth,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text.rich(
                        TextSpan(
                          children: [
                            const TextSpan(
                              text: 'NEXT GOAL  ',
                              style: _labelStyle,
                            ),
                            TextSpan(text: goal.title, style: _titleStyle),
                          ],
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (reward != null || cash != null) ...[
                      const SizedBox(width: 6),
                      // The suffixes keep their own share of the row and
                      // scale into it rather than pushing the title off
                      // the slot when both labels run wide.
                      Flexible(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerRight,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (reward != null) reward,
                              if (reward != null && cash != null)
                                const SizedBox(width: 6),
                              if (cash != null) cash,
                            ],
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  goal.detail,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: detailStyle,
                ),
              ],
            ),
          ),
        ),
      ),
      MiningNextGoalStripLayout.standard => Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text.rich(
            TextSpan(
              children: [
                const TextSpan(text: 'NEXT GOAL  ', style: _labelStyle),
                TextSpan(text: goal.title, style: _titleStyle),
              ],
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          Row(
            children: [
              Expanded(
                child: Text(
                  goal.detail,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: detailStyle,
                ),
              ),
              if (reward != null && cash != null) ...[
                const SizedBox(width: 6),
                // At narrow widths two independent 150px caps can consume
                // the whole detail row. Stacking them costs no extra row:
                // the detail already reserves two lines, while their shared
                // width is only the wider label.
                Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    _SuffixCap(child: reward),
                    _SuffixCap(child: cash),
                  ],
                ),
              ] else ...[
                if (reward != null) ...[
                  const SizedBox(width: 6),
                  _SuffixCap(child: reward),
                ],
                if (cash != null) ...[
                  const SizedBox(width: 6),
                  _SuffixCap(child: cash),
                ],
              ],
            ],
          ),
        ],
      ),
    };

    return Semantics(
      container: true,
      excludeSemantics: true,
      button: navigable,
      onTap: onTap,
      label: goal.semanticsLabel,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(8),
          child: Container(
            // The slot form fills the map's shared rectangle; the Site Deck
            // forms keep their fixed heights.
            height: switch (layout) {
              MiningNextGoalStripLayout.compact => 48.0,
              MiningNextGoalStripLayout.standard => 76.0,
              MiningNextGoalStripLayout.slot => null,
            },
            padding: EdgeInsets.fromLTRB(
              layout == MiningNextGoalStripLayout.slot ? 12 : 10,
              compact ? 2 : (layout == MiningNextGoalStripLayout.slot ? 8 : 4),
              navigable
                  ? (layout == MiningNextGoalStripLayout.slot ? 8 : 4)
                  : (layout == MiningNextGoalStripLayout.slot ? 12 : 10),
              compact ? 2 : (layout == MiningNextGoalStripLayout.slot ? 8 : 4),
            ),
            decoration: BoxDecoration(
              color: MiningTheme.panel,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: MiningTheme.accent.withAlpha(110)),
            ),
            child: Column(
              children: [
                Expanded(
                  child: Row(
                    children: [
                      const Icon(
                        Icons.flag_rounded,
                        color: MiningTheme.accent,
                        size: 18,
                      ),
                      const SizedBox(width: 8),
                      Expanded(child: body),
                      if (navigable)
                        const Icon(
                          Icons.chevron_right_rounded,
                          key: Key('next-goal-chevron'),
                          color: MiningTheme.secondaryText,
                          size: 20,
                        ),
                    ],
                  ),
                ),
                if (progress != null)
                  Padding(
                    padding: EdgeInsets.only(right: navigable ? 6 : 0),
                    child: _ProgressTrack(progress: progress),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Caps a portrait suffix label at the width production Orbitron needs today
/// (cash 139.7, reward 72.4 at 1.3 scale), so an unusually wide glyph or a
/// longer amount scales down instead of overflowing the shared detail row.
/// The current content renders at its natural width; only wider text scales.
class _SuffixCap extends StatelessWidget {
  const _SuffixCap({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: const BoxConstraints(maxWidth: 150),
    child: FittedBox(
      fit: BoxFit.scaleDown,
      alignment: Alignment.centerRight,
      child: child,
    ),
  );
}

/// Static fill with no implicit animation, so reduced motion needs no case.
class _ProgressTrack extends StatelessWidget {
  const _ProgressTrack({required this.progress});

  final double progress;

  @override
  Widget build(BuildContext context) => SizedBox(
    key: const Key('next-goal-progress-track'),
    height: 3,
    width: double.infinity,
    child: DecoratedBox(
      decoration: const BoxDecoration(color: Colors.white12),
      child: Align(
        alignment: Alignment.centerLeft,
        child: FractionallySizedBox(
          key: const Key('next-goal-progress-fill'),
          widthFactor: progress,
          heightFactor: 1,
          child: const ColoredBox(color: MiningTheme.accent),
        ),
      ),
    ),
  );
}
