import 'package:flutter/material.dart';
import 'package:horologium/mining/presentation/mining_theme.dart';

/// Compact action pill shared by the Site Deck step rows and the Star map.
class MiningActionPill extends StatelessWidget {
  const MiningActionPill({
    super.key,
    required this.icons,
    required this.text,
    required this.semanticLabel,
    required this.enabled,
    this.onTap,
    this.buttonKey,
    this.backgroundColor = MiningTheme.warning,
    this.foregroundColor = const Color(0xFF04121A),
    this.disabledForegroundColor = MiningTheme.secondaryText,
    this.compact = false,
  });

  final List<Widget> icons;
  final String text;
  final String semanticLabel;
  final bool enabled;
  final VoidCallback? onTap;
  final Key? buttonKey;
  final Color backgroundColor;
  final Color foregroundColor;
  final Color disabledForegroundColor;

  /// Tighter padding, text and icon gap for hosts that need the pill
  /// narrower — the world map sheet opts in; every other caller keeps the
  /// shipped metrics. Semantics, the 44dp target and [onTap] are identical.
  final bool compact;

  static const double horizontalPadding = 8;
  static const double compactHorizontalPadding = 3;
  static const double iconTextGap = 4;
  static const double compactIconTextGap = 2;
  static const double borderWidth = 1;
  static const TextStyle textStyle = TextStyle(
    fontFamily: 'Orbitron',
    fontSize: 13,
    fontWeight: FontWeight.w900,
  );
  static const TextStyle compactTextStyle = TextStyle(
    fontFamily: 'Orbitron',
    fontSize: 11,
    fontWeight: FontWeight.w900,
  );

  @override
  Widget build(BuildContext context) {
    final foreground = enabled ? foregroundColor : disabledForegroundColor;
    final effectiveOnTap = enabled ? onTap : null;
    return Tooltip(
      message: semanticLabel,
      child: Semantics(
        container: true,
        excludeSemantics: true,
        button: true,
        enabled: enabled,
        onTap: effectiveOnTap,
        label: semanticLabel,
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            key: buttonKey,
            onTap: effectiveOnTap,
            borderRadius: BorderRadius.circular(22),
            child: Container(
              constraints: BoxConstraints(
                minHeight: 44,
                // A short compact price must still offer a 44dp-wide target.
                minWidth: compact ? 44 : 0,
              ),
              padding: EdgeInsets.symmetric(
                horizontal: compact
                    ? compactHorizontalPadding
                    : horizontalPadding,
              ),
              decoration: BoxDecoration(
                color: enabled
                    ? backgroundColor
                    : backgroundColor.withAlpha(48),
                borderRadius: BorderRadius.circular(22),
                border: Border.all(
                  color: backgroundColor.withAlpha(200),
                  width: borderWidth,
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ...icons,
                  SizedBox(width: compact ? compactIconTextGap : iconTextGap),
                  Flexible(
                    child: Text(
                      text,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: (compact ? compactTextStyle : textStyle).copyWith(
                        color: foreground,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Square icon button for sheet actions such as the Star map's Unlock and
/// Travel.
class MiningSquareAction extends StatelessWidget {
  const MiningSquareAction({
    super.key,
    required this.buttonKey,
    required this.icon,
    required this.enabled,
    required this.semanticLabel,
    required this.onTap,
  });

  final Key buttonKey;
  final IconData icon;
  final bool enabled;
  final String semanticLabel;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: semanticLabel,
    child: Semantics(
      container: true,
      button: true,
      enabled: enabled,
      excludeSemantics: true,
      label: semanticLabel,
      onTap: onTap,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          key: buttonKey,
          onTap: onTap,
          borderRadius: BorderRadius.circular(12),
          child: Container(
            width: 52,
            height: 44,
            decoration: BoxDecoration(
              color: enabled ? MiningTheme.warning : const Color(0xFF13212F),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: enabled ? MiningTheme.warning : const Color(0xFF27405A),
              ),
            ),
            child: Icon(
              icon,
              size: 26,
              color: enabled
                  ? const Color(0xFF04121A)
                  : const Color(0xFF6F8098),
            ),
          ),
        ),
      ),
    ),
  );
}

/// Non-action chip with a tap-triggered tooltip bubble, shared by the Site
/// Deck chips and the Star map requirement chips.
class MiningTapChip extends StatelessWidget {
  const MiningTapChip({
    super.key,
    required this.child,
    required this.tooltip,
    required this.borderColor,
    this.semanticLabel,
  });

  final Widget child;
  final String tooltip;
  final Color borderColor;

  /// Accessible label; defaults to the tooltip for chips whose tooltip already
  /// names the value.
  final String? semanticLabel;

  static const double horizontalPadding = 5;
  static const double borderWidth = 1;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      container: true,
      excludeSemantics: true,
      label: semanticLabel ?? tooltip,
      child: Tooltip(
        triggerMode: TooltipTriggerMode.tap,
        message: tooltip,
        child: Container(
          padding: const EdgeInsets.symmetric(
            horizontal: horizontalPadding,
            vertical: 5,
          ),
          decoration: BoxDecoration(
            color: const Color(0xB8060A10),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: borderColor.withAlpha(90),
              width: borderWidth,
            ),
          ),
          child: child,
        ),
      ),
    );
  }
}
