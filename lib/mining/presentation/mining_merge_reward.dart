import 'package:flutter/material.dart';
import 'package:horologium/mining/mining_content.dart';
import 'package:horologium/mining/mining_grid.dart';
import 'package:horologium/mining/presentation/mining_theme.dart';
import 'package:horologium/mining/presentation/mining_visuals.dart';

/// One confirmed merge/upgrade's transient reward: the target dock bay or grid
/// cell, the committed new tier, and the sequence that restarts the one-shot
/// animation. Owned by [MiningShell]; never persisted.
@immutable
class MiningMergeReward {
  const MiningMergeReward({
    required this.sequence,
    required this.tier,
    this.bayId,
    this.cell,
  }) : assert((bayId == null) != (cell == null));

  final int sequence;
  final RigTier tier;
  final DockBayId? bayId;
  final MiningGridCell? cell;
}

/// The brief gold burst and `T2!`-style tier pop at a reward's actual target.
/// Pointer-transparent and semantics-excluded, so idle bays/cells keep their
/// exact styling and every tap or drag reaches the control beneath.
class MiningMergeRewardOverlay extends StatelessWidget {
  const MiningMergeRewardOverlay({
    super.key,
    required this.reward,
    required this.reducedMotion,
  });

  /// Matches the shell's reward lifetime.
  static const duration = Duration(milliseconds: 450);

  final MiningMergeReward reward;
  final bool reducedMotion;

  @override
  Widget build(BuildContext context) {
    final label = Text(
      '${reward.tier.name.toUpperCase()}!',
      key: const Key('mining-merge-reward-label'),
      style: const TextStyle(
        color: MiningTheme.warning,
        fontSize: 16,
        fontWeight: FontWeight.w900,
        shadows: [Shadow(color: Color(0xFF04121A), blurRadius: 4)],
      ),
    );
    // Reduced motion keeps the static new-tier label and drops the burst and
    // scale entirely, even when the setting changes mid-reward.
    if (reducedMotion) {
      return IgnorePointer(
        key: const Key('mining-merge-reward'),
        child: ExcludeSemantics(child: Center(child: label)),
      );
    }
    return IgnorePointer(
      key: const Key('mining-merge-reward'),
      child: ExcludeSemantics(
        child: TweenAnimationBuilder<double>(
          key: ValueKey<int>(reward.sequence),
          tween: Tween(begin: 0, end: 1),
          duration: duration,
          builder: (context, t, _) => Stack(
            clipBehavior: Clip.none,
            alignment: Alignment.center,
            children: [
              Positioned.fill(
                child: Opacity(
                  opacity: 1 - t,
                  child: Transform.scale(
                    scale: .6 + .9 * t,
                    child: Image.asset(
                      MiningVisuals.mergeBurst,
                      fit: BoxFit.contain,
                      // The shipped burst is cyan/pink; tint it with the
                      // label's gold so the reward reads as one gold cue.
                      color: MiningTheme.warning,
                      colorBlendMode: BlendMode.srcIn,
                      errorBuilder: (context, error, stackTrace) =>
                          const SizedBox.shrink(),
                    ),
                  ),
                ),
              ),
              Transform.scale(scale: .7 + .3 * t, child: label),
            ],
          ),
        ),
      ),
    );
  }
}
