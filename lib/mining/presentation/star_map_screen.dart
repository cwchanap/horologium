import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:horologium/mining/mining_content.dart';
import 'package:horologium/mining/mining_state.dart';
import 'package:horologium/mining/presentation/mining_action_pill.dart';
import 'package:horologium/mining/presentation/mining_dashed_border.dart';
import 'package:horologium/mining/presentation/mining_hud.dart';
import 'package:horologium/mining/presentation/mining_navigation.dart';
import 'package:horologium/mining/presentation/mining_theme.dart';
import 'package:horologium/mining/presentation/mining_visuals.dart';
import 'package:horologium/mining/star_map_view.dart';

const double _sheetBaseHeight = 124;

/// Landscape sheets narrower than [_sheetLandscapeMaxWidth] stack the resource
/// tiles under the title, which needs one more row.
const double _sheetNarrowLandscapeBaseHeight = 162;
const double _sheetPortraitMargin = 10;
const double _sheetPortraitBottomGap = 8;
const double _portraitHeaderFloor = 186;
const double _sheetLandscapeRightMargin = 12;
const double _sheetLandscapeGap = 6;
const double _sheetLandscapeMaxWidth = 320;
const double _sheetLandscapeWidthFraction = .42;
const double _landscapeHudInset = 6;
const double _landscapeCargoSize = 58;
const double _landscapeHudBottom = _landscapeHudInset + _landscapeCargoSize;
const double _sheetLandscapeTop = _landscapeHudBottom + 8;
const double _sheetLandscapeBottomGap = 4;
const double _canvasMinHeight = 240;

/// The largest label text the smallest supported canvas holds without names
/// covering other bodies. Larger canvases allow proportionally more, and the
/// sheet still names the selected body at the full text scale.
const double _mapLabelMaxScale = 1.3;
const Size _mapLabelMaxScaleCanvas = Size(360, 272);
const double _portraitCanvasTop = 112;
const double _landscapeCanvasTop = 56;
const double _compactLandscapeCanvasWidth = 320;
const double _compactLandscapeLeftEdgeInset = 36;
const double _compactLandscapeRightEdgeInset = 26;
const double _surveyIconSize = 15;
const double _requirementIconSize = 16;
const double _requirementIconGap = 7;
const double _requirementMinBarWidth = 24;
const double _requirementChipGap = 7;
const double _requirementCheckSize = 18;
const double _requirementChipHorizontalPadding =
    MiningTapChip.horizontalPadding * 2;
const double _requirementChipBorderWidth = MiningTapChip.borderWidth * 2;
const double _requirementMetChipWidth =
    _requirementIconSize +
    _requirementIconGap +
    _requirementCheckSize +
    _requirementChipHorizontalPadding +
    _requirementChipBorderWidth;
const double _requirementUnmetChipWidth =
    _requirementIconSize +
    _requirementIconGap +
    _requirementMinBarWidth +
    _requirementChipHorizontalPadding +
    _requirementChipBorderWidth;

double _textScale(TextScaler textScaler) => textScaler.scale(12) / 12;

double _measureTextWidth(BuildContext context, String text, TextStyle style) {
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

/// The one sheet-slot rectangle shared by the Star map screen and the shell's
/// result-panel bounds. The slot height is fixed per viewport and text scale
/// (at least the 124dp base, taller for a narrow landscape sheet) so selecting
/// a body never moves the map.
Rect starMapSheetRect(Size size, EdgeInsets padding, TextScaler textScaler) {
  final landscape = size.width > size.height;
  final growth = math.max(1.0, _textScale(textScaler));
  if (!landscape) {
    final height = _sheetBaseHeight * growth;
    final bottom =
        size.height -
        padding.bottom -
        MiningNavigationBar.height -
        _sheetPortraitBottomGap;
    final width =
        size.width - padding.left - padding.right - _sheetPortraitMargin * 2;
    final top = math.max(padding.top + _portraitHeaderFloor, bottom - height);
    return Rect.fromLTWH(
      padding.left + _sheetPortraitMargin,
      top,
      math.max(0, width),
      math.max(0, bottom - top),
    );
  }
  final usableWidth = size.width - padding.left - padding.right;
  final width = math.min(
    _sheetLandscapeMaxWidth,
    usableWidth * _sheetLandscapeWidthFraction,
  );
  final height =
      growth *
      (width < _sheetLandscapeMaxWidth
          ? _sheetNarrowLandscapeBaseHeight
          : _sheetBaseHeight);
  final navTop = size.height - padding.bottom - MiningNavigationBar.height;
  final hudBottom = padding.top + _landscapeHudBottom;
  final fittedHeight = math.max(
    0.0,
    math.min(height, navTop - _sheetLandscapeBottomGap - hudBottom),
  );
  final top = math.max(
    hudBottom,
    math.min(
      padding.top + _sheetLandscapeTop,
      navTop - fittedHeight - _sheetLandscapeBottomGap,
    ),
  );
  return Rect.fromLTWH(
    size.width - padding.right - _sheetLandscapeRightMargin - width,
    top,
    width,
    fittedHeight,
  );
}

/// The portrait map canvas rectangle: between the HUD/title band and the sheet.
Rect _portraitCanvasRect(Size size, EdgeInsets padding, TextScaler textScaler) {
  final sheet = starMapSheetRect(size, padding, textScaler);
  final top = padding.top + _portraitCanvasTop;
  return Rect.fromLTRB(
    padding.left,
    top,
    size.width - padding.right,
    math.max(top, sheet.top),
  );
}

class StarMapScreen extends StatefulWidget {
  const StarMapScreen({
    super.key,
    required this.view,
    required this.content,
    required this.onSurvey,
    required this.onUnlock,
    required this.onTravel,
    required this.onRelaunch,
    this.onDestinationSelected,
    this.selectedDestination = MiningNavigationDestination.starMap,
    this.cash = 0,
    this.cargo = 0,
    this.capacity = 0,
    this.projectedValue = 0,
  });

  final StarMapView view;
  final MiningContentRegistry content;
  final ValueChanged<MiningPlanetId> onSurvey;
  final ValueChanged<MiningPlanetId> onUnlock;
  final ValueChanged<MiningPlanetId> onTravel;
  final VoidCallback onRelaunch;
  final ValueChanged<MiningNavigationDestination>? onDestinationSelected;
  final MiningNavigationDestination selectedDestination;
  final int cash;
  final double cargo;
  final double capacity;
  final int projectedValue;

  @override
  State<StarMapScreen> createState() => _StarMapScreenState();
}

class _StarMapScreenState extends State<StarMapScreen> {
  MiningPlanetId? _selectedBodyId;

  @override
  void didUpdateWidget(StarMapScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    final selected = _selectedBodyId;
    if (selected != null &&
        widget.view.body(selected).state == PlanetBodyState.unknown) {
      _selectedBodyId = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final size = constraints.hasBoundedWidth && constraints.hasBoundedHeight
            ? constraints.biggest
            : media.size;
        return _buildScreen(context, media, size);
      },
    );
  }

  /// Pins the acted-on body, so the sheet does not jump to the next suggestion
  /// once the action settles.
  ValueChanged<MiningPlanetId> _pinned(ValueChanged<MiningPlanetId> action) =>
      (id) {
        setState(() => _selectedBodyId = id);
        action(id);
      };

  Widget _buildScreen(BuildContext context, MediaQueryData media, Size size) {
    final padding = media.padding;
    final textScaler = media.textScaler;
    final landscape = size.width > size.height;
    final sheetRect = starMapSheetRect(size, padding, textScaler);
    late final canvasRect = _portraitCanvasRect(size, padding, textScaler);
    final view = widget.view;
    final selectedId = _selectedBodyId;
    final effectiveSelectedId =
        selectedId != null &&
            view.body(selectedId).state != PlanetBodyState.unknown
        ? selectedId
        : view.suggestedBodyId;
    final selectedBody = view.body(effectiveSelectedId);

    return ColoredBox(
      key: const Key('star-map-screen'),
      color: const Color(0xFF060A10),
      child: Stack(
        children: [
          const Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: RadialGradient(
                  center: Alignment(0, -.68),
                  radius: .9,
                  colors: [Color(0xFF16233A), Color(0xFF060A10)],
                ),
              ),
            ),
          ),
          if (landscape)
            Positioned.fill(
              child: _LandscapeMapLayer(
                view: view,
                content: widget.content,
                selectedBodyId: effectiveSelectedId,
                textScaler: textScaler,
                padding: padding,
                sheetRect: sheetRect,
                cash: widget.cash,
                cargo: widget.cargo,
                capacity: widget.capacity,
                projectedValue: widget.projectedValue,
                onRelaunch: widget.onRelaunch,
                onSelect: (id) => setState(() => _selectedBodyId = id),
              ),
            )
          else ...[
            Positioned(
              left: canvasRect.left,
              top: canvasRect.top,
              width: math.max(0, canvasRect.width),
              height: math.max(0, canvasRect.height),
              child: SingleChildScrollView(
                key: const Key('star-map-scroll'),
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    _StarMapCanvas(
                      view: view,
                      content: widget.content,
                      selectedBodyId: effectiveSelectedId,
                      landscape: landscape,
                      textScaler: textScaler,
                      width: math.max(0, canvasRect.width),
                      availableHeight: math.max(0, canvasRect.height),
                      onSelect: (id) => setState(() => _selectedBodyId = id),
                    ),
                    Positioned(left: 16, top: 0, child: _MapTitle(view: view)),
                    if (view.isRelaunchUnlocked)
                      Positioned(
                        left: 14,
                        top: 26,
                        child: _RelaunchPill(
                          view: view,
                          onRelaunch: widget.onRelaunch,
                        ),
                      ),
                  ],
                ),
              ),
            ),
            Positioned(
              top: padding.top + 54,
              left: padding.left,
              child: MiningCashChip(cash: widget.cash),
            ),
            Positioned(
              top: padding.top + 50,
              right: padding.right + 12,
              child: MiningCargoGauge(
                cargo: widget.cargo,
                capacity: widget.capacity,
                projectedValue: widget.projectedValue,
                size: 80,
              ),
            ),
          ],
          Positioned(
            left: sheetRect.left,
            top: sheetRect.top,
            width: sheetRect.width,
            height: sheetRect.height,
            child: _BodySheet(
              key: const Key('star-map-sheet'),
              body: selectedBody,
              view: view,
              content: widget.content,
              onSurvey: _pinned(widget.onSurvey),
              onUnlock: _pinned(widget.onUnlock),
              onTravel: _pinned(widget.onTravel),
            ),
          ),
          Positioned(
            left: padding.left,
            right: padding.right,
            bottom: padding.bottom,
            child: MiningNavigationBar(
              selected: widget.selectedDestination,
              onDestinationSelected: widget.onDestinationSelected ?? (_) {},
            ),
          ),
        ],
      ),
    );
  }
}

class _RelaunchPill extends StatelessWidget {
  const _RelaunchPill({required this.view, required this.onRelaunch});

  final StarMapView view;
  final VoidCallback onRelaunch;

  @override
  Widget build(BuildContext context) {
    final enabled = view.canRelaunch;
    final foreground = enabled
        ? const Color(0xFF04121A)
        : MiningTheme.secondaryText;
    return KeyedSubtree(
      key: const Key('star-map-relaunch'),
      child: MiningActionPill(
        buttonKey: const Key('star-map-relaunch-action'),
        icons: [Icon(Icons.replay_rounded, size: 20, color: foreground)],
        text: formatSaleMultiplier(view.nextSaleMultiplier),
        semanticLabel:
            'Relaunch the run at '
            '${formatSaleMultiplier(view.nextSaleMultiplier)} sales',
        enabled: enabled,
        onTap: enabled ? onRelaunch : null,
        backgroundColor: MiningTheme.highlight,
        foregroundColor: const Color(0xFF04121A),
      ),
    );
  }
}

enum _LandscapeSlot { canvas, cash, title, relaunch, cargo }

/// Landscape canvas plus HUD laid out together so the canvas can reserve the
/// HUD band only when a body node would collide with it, keeping the 874x402
/// composition unchanged while narrow canvases stay clear of the HUD.
class _LandscapeMapLayer extends StatelessWidget {
  const _LandscapeMapLayer({
    required this.view,
    required this.content,
    required this.selectedBodyId,
    required this.textScaler,
    required this.padding,
    required this.sheetRect,
    required this.cash,
    required this.cargo,
    required this.capacity,
    required this.projectedValue,
    required this.onRelaunch,
    required this.onSelect,
  });

  final StarMapView view;
  final MiningContentRegistry content;
  final MiningPlanetId selectedBodyId;
  final TextScaler textScaler;
  final EdgeInsets padding;
  final Rect sheetRect;
  final int cash;
  final double cargo;
  final double capacity;
  final int projectedValue;
  final VoidCallback onRelaunch;
  final ValueChanged<MiningPlanetId> onSelect;

  @override
  Widget build(BuildContext context) {
    final relaunchUnlocked = view.isRelaunchUnlocked;
    return CustomMultiChildLayout(
      delegate: _LandscapeMapLayoutDelegate(
        view: view,
        padding: padding,
        textScaler: textScaler,
        sheetRect: sheetRect,
        relaunchUnlocked: relaunchUnlocked,
      ),
      children: [
        LayoutId(
          id: _LandscapeSlot.canvas,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final width = constraints.hasBoundedWidth
                  ? math.max(0.0, constraints.maxWidth)
                  : 0.0;
              final availableHeight = constraints.hasBoundedHeight
                  ? math.max(0.0, constraints.maxHeight)
                  : 0.0;
              return SingleChildScrollView(
                key: const Key('star-map-scroll'),
                child: _StarMapCanvas(
                  view: view,
                  content: content,
                  selectedBodyId: selectedBodyId,
                  landscape: true,
                  textScaler: textScaler,
                  width: width,
                  availableHeight: availableHeight,
                  onSelect: onSelect,
                ),
              );
            },
          ),
        ),
        LayoutId(
          id: _LandscapeSlot.cash,
          child: Padding(
            padding: const EdgeInsets.only(top: 4),
            child: MiningCashChip(cash: cash),
          ),
        ),
        LayoutId(
          id: _LandscapeSlot.title,
          child: _MapTitle(view: view),
        ),
        if (relaunchUnlocked)
          LayoutId(
            id: _LandscapeSlot.relaunch,
            child: _RelaunchPill(view: view, onRelaunch: onRelaunch),
          ),
        LayoutId(
          id: _LandscapeSlot.cargo,
          child: MiningCargoGauge(
            cargo: cargo,
            capacity: capacity,
            projectedValue: projectedValue,
            size: _landscapeCargoSize,
          ),
        ),
      ],
    );
  }
}

class _LandscapeMapLayoutDelegate extends MultiChildLayoutDelegate {
  _LandscapeMapLayoutDelegate({
    required this.view,
    required this.padding,
    required this.textScaler,
    required this.sheetRect,
    required this.relaunchUnlocked,
  });

  final StarMapView view;
  final EdgeInsets padding;
  final TextScaler textScaler;
  final Rect sheetRect;
  final bool relaunchUnlocked;

  @override
  Size getSize(BoxConstraints constraints) => constraints.biggest;

  @override
  void performLayout(Size size) {
    final cash = layoutChild(_LandscapeSlot.cash, BoxConstraints.loose(size));
    final cashOffset = Offset(padding.left, padding.top + 6);
    positionChild(_LandscapeSlot.cash, cashOffset);
    final cashRect = cashOffset & cash;

    final titleLeft = cashOffset.dx + cash.width + 12;
    final titleOffset = Offset(titleLeft, padding.top + 6 + 20);
    final title = layoutChild(
      _LandscapeSlot.title,
      BoxConstraints.loose(
        Size(math.max(0.0, size.width - titleLeft), size.height),
      ),
    );
    positionChild(_LandscapeSlot.title, titleOffset);
    final titleRect = titleOffset & title;

    Rect? relaunchRect;
    if (relaunchUnlocked) {
      final relaunchRight = sheetRect.left - _sheetLandscapeGap;
      final relaunch = layoutChild(
        _LandscapeSlot.relaunch,
        BoxConstraints.loose(
          Size(
            math.max(
              0.0,
              math.min(size.width - titleLeft, relaunchRight - padding.left),
            ),
            size.height,
          ),
        ),
      );
      var relaunchLeft = titleLeft;
      var relaunchTop = titleOffset.dy + title.height + 8;
      if (relaunchLeft + relaunch.width > relaunchRight) {
        relaunchLeft = math.max(padding.left, relaunchRight - relaunch.width);
        if (relaunchLeft < cashRect.right &&
            relaunchLeft + relaunch.width > cashRect.left) {
          relaunchTop = math.max(relaunchTop, cashRect.bottom + 8);
        }
      }
      final relaunchOffset = Offset(relaunchLeft, relaunchTop);
      positionChild(_LandscapeSlot.relaunch, relaunchOffset);
      relaunchRect = relaunchOffset & relaunch;
    }

    final cargo = layoutChild(_LandscapeSlot.cargo, BoxConstraints.loose(size));
    final cargoOffset = Offset(
      size.width - (padding.right + 12) - cargo.width,
      padding.top + _landscapeHudInset,
    );
    positionChild(_LandscapeSlot.cargo, cargoOffset);
    final cargoRect = cargoOffset & cargo;

    final navTop = size.height - padding.bottom - MiningNavigationBar.height;
    final canvasLeft = padding.left;
    final canvasWidth = math.max(
      0.0,
      sheetRect.left - _sheetLandscapeGap - canvasLeft,
    );
    final candidateTop = padding.top + _landscapeCanvasTop;
    final candidateHeight = math.max(0.0, navTop - candidateTop);
    final metrics = _StarMapMetrics.resolve(
      view: view,
      width: canvasWidth,
      availableHeight: candidateHeight,
      landscape: true,
      textScaler: textScaler,
    );
    final hudRects = [
      cashRect,
      titleRect,
      if (relaunchRect != null) relaunchRect,
      cargoRect,
    ];
    final candidateOrigin = Offset(canvasLeft, candidateTop);
    final overlapsHud = view.bodies.any((body) {
      final column = metrics.columnRect(body).shift(candidateOrigin);
      return hudRects.any(column.overlaps);
    });
    var canvasTop = candidateTop;
    if (overlapsHud) {
      final hudBottom = hudRects.fold<double>(
        0,
        (bottom, rect) => math.max(bottom, rect.bottom),
      );
      canvasTop = math.max(candidateTop, hudBottom);
    }
    final canvasHeight = math.max(0.0, navTop - canvasTop);
    layoutChild(
      _LandscapeSlot.canvas,
      BoxConstraints.tightFor(width: canvasWidth, height: canvasHeight),
    );
    positionChild(_LandscapeSlot.canvas, Offset(canvasLeft, canvasTop));
  }

  @override
  bool shouldRelayout(_LandscapeMapLayoutDelegate oldDelegate) =>
      oldDelegate.view != view ||
      oldDelegate.padding != padding ||
      oldDelegate.textScaler != textScaler ||
      oldDelegate.sheetRect != sheetRect ||
      oldDelegate.relaunchUnlocked != relaunchUnlocked;
}

class _MapTitle extends StatelessWidget {
  const _MapTitle({required this.view});

  final StarMapView view;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      const Text(
        'STAR MAP',
        key: Key('star-map-title'),
        style: TextStyle(
          color: Colors.white54,
          fontSize: 12,
          fontWeight: FontWeight.w800,
          letterSpacing: 1.9,
        ),
      ),
      if (view.relaunchCount > 0) ...[
        const SizedBox(width: 12),
        const Icon(
          Icons.replay_rounded,
          color: MiningTheme.highlight,
          size: 14,
        ),
        const SizedBox(width: 3),
        Text(
          formatSaleMultiplier(
            MiningContentRegistry.saleMultiplier(view.relaunchCount),
          ),
          key: const Key('star-map-multiplier'),
          style: const TextStyle(
            color: MiningTheme.highlight,
            fontSize: 12,
            fontWeight: FontWeight.w800,
            letterSpacing: .5,
          ),
        ),
      ],
    ],
  );
}

/// The deterministic map geometry shared by the canvas and the landscape HUD
/// overlap check, so node placement and the reserved HUD band cannot drift.
class _StarMapMetrics {
  const _StarMapMetrics({
    required this.contentHeight,
    required this.textScaler,
    required this.discSize,
    required this.labelWidth,
    required this.lineHeight,
    required this.centers,
  });

  factory _StarMapMetrics.resolve({
    required StarMapView view,
    required double width,
    required double availableHeight,
    required bool landscape,
    required TextScaler textScaler,
  }) {
    final contentHeight = math.max(_canvasMinHeight, availableHeight);
    final canvasGrowth = math.min(
      width / _mapLabelMaxScaleCanvas.width,
      contentHeight / _mapLabelMaxScaleCanvas.height,
    );
    final labelScaler = textScaler.clamp(
      maxScaleFactor: _mapLabelMaxScale * math.max(1, canvasGrowth),
    );
    final scale = _textScale(labelScaler);
    final discSize = contentHeight > 330 ? 60.0 : 44.0;
    final compactPortrait = !landscape && discSize == 44;
    final topInset = landscape ? 22.0 : (compactPortrait ? 24.0 : 42.0);
    final lineHeight = 11 * 1.2 * scale;
    final bottomInset = compactPortrait
        ? discSize + 14 + 2 * lineHeight
        : discSize + 18 + 2 * lineHeight;
    final span = math.max(0.0, contentHeight - topInset - bottomInset);
    final insetX = math.min(50 * scale, width * .3);
    final compactLandscape = landscape && width < _compactLandscapeCanvasWidth;
    final insetLeft = compactLandscape
        ? math.max(discSize / 2, _compactLandscapeLeftEdgeInset * scale)
        : insetX;
    final insetRight = compactLandscape
        ? math.max(discSize / 2, _compactLandscapeRightEdgeInset * scale)
        : insetX;
    final labelWidth = 96 * scale;
    final usableWidth = math.max(0.0, width - insetLeft - insetRight);
    final centers = <MiningPlanetId, Offset>{
      for (final body in view.bodies)
        body.id: Offset(
          insetLeft + body.position.dx * usableWidth,
          topInset + body.position.dy * span + discSize / 2,
        ),
    };
    return _StarMapMetrics(
      contentHeight: contentHeight,
      textScaler: labelScaler,
      discSize: discSize,
      labelWidth: labelWidth,
      lineHeight: lineHeight,
      centers: centers,
    );
  }

  final double contentHeight;

  /// The ambient scaler, capped so names never cover other bodies.
  final TextScaler textScaler;
  final double discSize;
  final double labelWidth;
  final double lineHeight;
  final Map<MiningPlanetId, Offset> centers;

  /// The full node column (pin slot, disc, name and pips) for [body], relative
  /// to the canvas top-left.
  Rect columnRect(StarMapBodyView body) {
    final center = centers[body.id]!;
    final top = center.dy - discSize / 2 - 21;
    final left = center.dx - labelWidth / 2;
    final known = body.state != PlanetBodyState.unknown;
    var height = 21 + discSize;
    if (known) {
      final lines = body.name.contains(' ') ? 2 : 1;
      height += 4 + lines * lineHeight;
      if (body.state == PlanetBodyState.reached) height += 4 + 6;
    }
    return Rect.fromLTWH(left, top, labelWidth, height);
  }
}

class _StarMapCanvas extends StatelessWidget {
  const _StarMapCanvas({
    required this.view,
    required this.content,
    required this.selectedBodyId,
    required this.landscape,
    required this.textScaler,
    required this.width,
    required this.availableHeight,
    required this.onSelect,
  });

  final StarMapView view;
  final MiningContentRegistry content;
  final MiningPlanetId selectedBodyId;
  final bool landscape;
  final TextScaler textScaler;
  final double width;
  final double availableHeight;
  final ValueChanged<MiningPlanetId> onSelect;

  @override
  Widget build(BuildContext context) {
    final metrics = _StarMapMetrics.resolve(
      view: view,
      width: width,
      availableHeight: availableHeight,
      landscape: landscape,
      textScaler: textScaler,
    );
    return SizedBox(
      width: width,
      height: metrics.contentHeight,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned.fill(
            child: CustomPaint(
              key: const Key('star-map-routes'),
              painter: _StarMapRoutePainter(
                routes: view.routes,
                centers: metrics.centers,
              ),
            ),
          ),
          for (final body in view.bodies)
            Positioned(
              left: metrics.centers[body.id]!.dx - metrics.labelWidth / 2,
              top: metrics.centers[body.id]!.dy - metrics.discSize / 2 - 21,
              width: metrics.labelWidth,
              child: _BodyNode(
                body: body,
                content: content,
                active: view.activeBodyId == body.id,
                selected: selectedBodyId == body.id,
                discSize: metrics.discSize,
                labelWidth: metrics.labelWidth,
                textScaler: metrics.textScaler,
                onSelect: () => onSelect(body.id),
              ),
            ),
        ],
      ),
    );
  }
}

class _BodyNode extends StatelessWidget {
  const _BodyNode({
    required this.body,
    required this.content,
    required this.active,
    required this.selected,
    required this.discSize,
    required this.labelWidth,
    required this.textScaler,
    required this.onSelect,
  });

  final StarMapBodyView body;
  final MiningContentRegistry content;
  final bool active;
  final bool selected;
  final double discSize;
  final double labelWidth;
  final TextScaler textScaler;
  final VoidCallback onSelect;

  @override
  Widget build(BuildContext context) {
    final known = body.state != PlanetBodyState.unknown;
    final label = _semanticLabel();
    final Widget nodeButton;
    if (!known) {
      nodeButton = Semantics(
        key: Key('star-map-node-${body.id.name}'),
        container: true,
        excludeSemantics: true,
        button: true,
        enabled: false,
        label: label,
        child: SizedBox(
          width: math.max(44, discSize),
          height: math.max(44, discSize),
          child: Center(
            child: CustomPaint(
              painter: const MiningDashedRoundedBorderPainter(
                color: Color(0xFF3F5270),
                radius: 14,
                strokeWidth: 1.5,
              ),
              child: Container(
                width: 28,
                height: 28,
                alignment: Alignment.center,
                decoration: const BoxDecoration(
                  color: Color(0xFF07101D),
                  shape: BoxShape.circle,
                ),
                child: const ExcludeSemantics(
                  child: Text(
                    '?',
                    style: TextStyle(
                      fontFamily: 'Orbitron',
                      color: Color(0xFF5D7194),
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    } else {
      nodeButton = Semantics(
        key: Key('star-map-node-${body.id.name}'),
        container: true,
        excludeSemantics: true,
        button: true,
        enabled: true,
        label: label,
        onTap: onSelect,
        child: SizedBox(
          width: discSize,
          height: discSize,
          child: Stack(
            clipBehavior: Clip.none,
            alignment: Alignment.center,
            children: [
              if (selected)
                Positioned(
                  left: -5,
                  top: -5,
                  width: discSize + 10,
                  height: discSize + 10,
                  child: Container(
                    decoration: const BoxDecoration(
                      color: Color(0x2EFFFFFF),
                      shape: BoxShape.circle,
                    ),
                  ),
                ),
              _discButton(),
            ],
          ),
        ),
      );
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          height: 21,
          child: active
              ? Align(
                  alignment: Alignment.topCenter,
                  child: Icon(
                    Icons.location_on_rounded,
                    key: Key('star-map-pin-${body.id.name}'),
                    color: MiningTheme.highlight,
                    size: 18,
                  ),
                )
              : null,
        ),
        SizedBox(
          width: labelWidth,
          height: discSize,
          child: Center(child: nodeButton),
        ),
        if (known) ...[
          const SizedBox(height: 4),
          Text(
            _displayName,
            key: Key('star-map-name-${body.id.name}'),
            textScaler: textScaler,
            textAlign: TextAlign.center,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontFamily: 'Orbitron',
              fontSize: 11,
              height: 1.2,
              fontWeight: FontWeight.w700,
              color: body.state == PlanetBodyState.detected
                  ? const Color(0xFFC6D2E2)
                  : Colors.white,
            ),
          ),
          if (body.state == PlanetBodyState.reached) ...[
            const SizedBox(height: 4),
            _pips(),
          ],
        ],
      ],
    );
  }

  String get _displayName {
    final index = body.name.indexOf(' ');
    return index < 0
        ? body.name
        : '${body.name.substring(0, index)}\n${body.name.substring(index + 1)}';
  }

  Widget _pips() => Row(
    key: Key('star-map-pips-${body.id.name}'),
    mainAxisSize: MainAxisSize.min,
    children: [
      for (var index = 0; index < body.siteCount; index++) ...[
        Container(
          width: 6,
          height: 6,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: index < body.commissionedCount
                ? MiningTheme.warning
                : const Color(0x3DFFFFFF),
          ),
        ),
        if (index != body.siteCount - 1) const SizedBox(width: 4),
      ],
    ],
  );

  Widget _discButton() {
    final state = body.state;
    final ringColor = switch (state) {
      PlanetBodyState.reached => MiningTheme.highlight,
      PlanetBodyState.surveyed => MiningTheme.warning,
      PlanetBodyState.detected => const Color(0xFF8FA1B8),
      PlanetBodyState.unknown => const Color(0xFF3F5270),
    };
    final art = Image.asset(
      content.planet(body.id).planetAsset,
      key: Key('star-map-art-${body.id.name}'),
      fit: BoxFit.contain,
      errorBuilder: (_, _, _) => Icon(
        Icons.public_rounded,
        color: Colors.white24,
        size: discSize * .5,
      ),
    );
    Widget child = ClipOval(child: art);
    if (state == PlanetBodyState.detected) {
      child = ColorFiltered(
        colorFilter: const ColorFilter.matrix([
          .2126,
          .7152,
          .0722,
          0,
          0,
          .2126,
          .7152,
          .0722,
          0,
          0,
          .2126,
          .7152,
          .0722,
          0,
          0,
          0,
          0,
          0,
          .75,
          0,
        ]),
        child: Opacity(opacity: .7, child: child),
      );
    }
    final disc = Container(
      width: discSize,
      height: discSize,
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: const Color(0xFF07101D),
        border: state == PlanetBodyState.detected
            ? null
            : Border.all(color: ringColor, width: 2),
        boxShadow: state == PlanetBodyState.reached
            ? [
                BoxShadow(
                  color: MiningTheme.highlight.withAlpha(64),
                  blurRadius: 12,
                ),
              ]
            : null,
      ),
      child: child,
    );
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        onTap: onSelect,
        customBorder: const CircleBorder(),
        excludeFromSemantics: true,
        child: state == PlanetBodyState.detected
            ? CustomPaint(
                foregroundPainter: MiningDashedRoundedBorderPainter(
                  color: ringColor,
                  radius: discSize / 2,
                  strokeWidth: 2,
                ),
                child: disc,
              )
            : disc,
      ),
    );
  }

  String _semanticLabel() {
    switch (body.state) {
      case PlanetBodyState.unknown:
        return 'Unknown body';
      case PlanetBodyState.detected:
        return '${body.name}, detected';
      case PlanetBodyState.surveyed:
        return '${body.name}, surveyed';
      case PlanetBodyState.reached:
        final here = active ? ', you are here' : '';
        return '${body.name}, reached, ${body.commissionedCount} of '
            '${body.siteCount} sites commissioned$here';
    }
  }
}

class _StarMapRoutePainter extends CustomPainter {
  const _StarMapRoutePainter({required this.routes, required this.centers});

  final List<StarMapRouteView> routes;
  final Map<MiningPlanetId, Offset> centers;

  @override
  void paint(Canvas canvas, Size size) {
    for (final route in routes) {
      final from = centers[route.from];
      final to = centers[route.to];
      if (from == null || to == null) continue;
      switch (route.kind) {
        case StarMapRouteKind.heldHeld:
          canvas.drawLine(
            from,
            to,
            Paint()
              ..color = const Color(0xFF18FFFF)
              ..strokeWidth = 2
              ..strokeCap = StrokeCap.round,
          );
        case StarMapRouteKind.heldNext:
          _dashed(
            canvas,
            from,
            to,
            Paint()
              ..color = const Color(0xFFFFD54A)
              ..strokeWidth = 2
              ..strokeCap = StrokeCap.round,
          );
        case StarMapRouteKind.unknown:
          _dashed(
            canvas,
            from,
            to,
            Paint()
              ..color = const Color(0xFF3F5270)
              ..strokeWidth = 1.5
              ..strokeCap = StrokeCap.round,
          );
      }
    }
  }

  void _dashed(Canvas canvas, Offset from, Offset to, Paint paint) {
    final delta = to - from;
    final length = delta.distance;
    if (length <= 0) return;
    final direction = delta / length;
    var start = 0.0;
    while (start < length) {
      final end = math.min(start + 2, length);
      canvas.drawLine(from + direction * start, from + direction * end, paint);
      start += 9;
    }
  }

  @override
  bool shouldRepaint(_StarMapRoutePainter oldDelegate) =>
      oldDelegate.routes != routes || oldDelegate.centers != centers;
}

class _BodySheet extends StatelessWidget {
  const _BodySheet({
    super.key,
    required this.body,
    required this.view,
    required this.content,
    required this.onSurvey,
    required this.onUnlock,
    required this.onTravel,
  });

  final StarMapBodyView body;
  final StarMapView view;
  final MiningContentRegistry content;
  final ValueChanged<MiningPlanetId> onSurvey;
  final ValueChanged<MiningPlanetId> onUnlock;
  final ValueChanged<MiningPlanetId> onTravel;

  @override
  Widget build(BuildContext context) {
    if (body.state == PlanetBodyState.unknown) return const SizedBox.shrink();
    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFF0E1828),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFF24526A), width: 1.5),
      ),
      padding: const EdgeInsets.all(12),
      child: LayoutBuilder(
        builder: (context, inner) {
          final stacked = _stacksHeader(context, inner.maxWidth);
          final header = _header(stacked: stacked);
          const gap = SizedBox(height: 9);
          final footer = _footer(stacked: stacked, width: inner.maxWidth);
          // Only a split-screen sliver has no room beside the pinned action.
          if (inner.maxHeight <= 44 + 9) {
            return SingleChildScrollView(
              primary: false,
              child: Column(children: [header, gap, footer]),
            );
          }
          return Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Flexible(
                child: SingleChildScrollView(primary: false, child: header),
              ),
              gap,
              footer,
            ],
          );
        },
      ),
    );
  }

  bool get _detected => body.state == PlanetBodyState.detected;

  TextStyle get _titleStyle => TextStyle(
    fontFamily: 'Orbitron',
    fontSize: 15,
    fontWeight: FontWeight.w700,
    height: 1.15,
    color: _detected ? const Color(0xFFC6D2E2) : Colors.white,
  );

  /// Whether the title's longest word does not fit beside the art and the
  /// trailing survey pill or resource tiles.
  bool _stacksHeader(BuildContext context, double width) {
    final trailingWidth = _detected
        ? MiningActionPill.horizontalPadding * 2 +
              MiningActionPill.borderWidth * 2 +
              _surveyIconSize +
              MiningActionPill.iconTextGap +
              _measureTextWidth(
                context,
                formatMiningCompact(_surveyCost),
                MiningActionPill.textStyle,
              )
        : body.resources.length * 32.0 +
              math.max(0, body.resources.length - 1) * 7.0;
    final longestWordWidth = body.name
        .split(' ')
        .map((word) => _measureTextWidth(context, word, _titleStyle))
        .reduce(math.max);
    return width < 42 + 10 + 8 + trailingWidth + longestWordWidth;
  }

  Widget _header({required bool stacked}) {
    Image planetArt(double size) => Image.asset(
      content.planet(body.id).planetAsset,
      width: size,
      height: size,
      fit: BoxFit.contain,
      errorBuilder: (_, _, _) =>
          const Icon(Icons.public_rounded, color: Colors.white24, size: 36),
    );
    final art = planetArt(stacked ? 36 : 42);
    final title = Text(
      body.name,
      key: const Key('star-map-sheet-title'),
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: _titleStyle,
    );
    final leadingArt = _detected
        ? ColorFiltered(
            colorFilter: const ColorFilter.matrix([
              .3,
              .59,
              .11,
              0,
              0,
              .3,
              .59,
              .11,
              0,
              0,
              .3,
              .59,
              .11,
              0,
              0,
              0,
              0,
              0,
              .75,
              0,
            ]),
            child: art,
          )
        : art;
    final titleRow = ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 44),
      child: Row(
        children: [
          leadingArt,
          SizedBox(width: stacked ? 8 : 10),
          Expanded(child: title),
          if (!stacked) ...[
            const SizedBox(width: 8),
            _detected ? _surveyPill() : _resourceTiles(),
          ],
        ],
      ),
    );
    // A stacked detected body keeps its survey pill in the pinned footer.
    if (!stacked || _detected) return titleRow;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [titleRow, const SizedBox(height: 6), _resourceTiles()],
    );
  }

  int get _surveyCost => body.requirements
      .firstWhere(
        (requirement) => requirement.kind == StarMapRequirementKind.survey,
      )
      .need;

  Widget _surveyPill() {
    final cost = _surveyCost;
    final enabled = body.canAct;
    final foreground = enabled
        ? const Color(0xFF04121A)
        : MiningTheme.secondaryText;
    final action = 'Survey ${body.name} for ${groupMiningThousands(cost)} cash';
    final label = enabled ? action : _blockedLabel(action);
    return MiningActionPill(
      buttonKey: Key('mining-star-map-survey-${body.id.name}'),
      icons: [
        Icon(Icons.radar_rounded, size: _surveyIconSize, color: foreground),
      ],
      text: formatMiningCompact(cost),
      semanticLabel: label,
      enabled: enabled,
      onTap: enabled ? () => onSurvey(body.id) : null,
    );
  }

  Widget _resourceTiles() => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      for (var index = 0; index < body.resources.length; index++) ...[
        _resourceTile(body.resources[index]),
        if (index != body.resources.length - 1) const SizedBox(width: 7),
      ],
    ],
  );

  Widget _resourceTile(StarMapResourceView view) {
    final silhouette =
        MiningContentRegistry.resourceSilhouettes[view.resource]!;
    final tile = Stack(
      clipBehavior: Clip.none,
      children: [
        Container(
          width: 32,
          height: 32,
          decoration: BoxDecoration(
            color: silhouette.color.withValues(alpha: .11),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: silhouette.color.withAlpha(150),
              width: 1.5,
            ),
          ),
          child: Center(
            child: MiningResourceIcon(
              resource: view.resource,
              content: content,
              size: 20,
            ),
          ),
        ),
        if (!view.isMined)
          Positioned(
            top: -8,
            right: -7,
            child: Icon(
              Icons.star_rounded,
              key: Key(
                'star-map-resource-star-${body.id.name}-${view.resource.name}',
              ),
              size: 14,
              color: MiningTheme.warning,
            ),
          ),
      ],
    );
    return Semantics(
      container: true,
      excludeSemantics: true,
      label: '${silhouette.name}${view.isMined ? '' : ', not mined yet'}',
      child: SizedBox(
        key: Key('star-map-resource-${body.id.name}-${view.resource.name}'),
        width: 32,
        height: 32,
        child: tile,
      ),
    );
  }

  Widget _footer({required bool stacked, required double width}) {
    switch (body.state) {
      case PlanetBodyState.detected:
        return SizedBox(
          height: 44,
          child: Row(
            children: [
              Expanded(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Row(
                    children: [
                      for (var index = 0; index < body.siteCount; index++) ...[
                        _unknownSiteTile(index),
                        if (index != body.siteCount - 1)
                          const SizedBox(width: 7),
                      ],
                    ],
                  ),
                ),
              ),
              if (stacked) ...[
                const SizedBox(width: 8),
                ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: math.max(0, width - 8)),
                  child: _surveyPill(),
                ),
              ],
            ],
          ),
        );
      case PlanetBodyState.surveyed:
        return SizedBox(
          height: 44,
          child: Row(
            children: [
              Expanded(child: _requirementChips()),
              const SizedBox(width: 8),
              _rocketAction(),
            ],
          ),
        );
      case PlanetBodyState.reached:
        return SizedBox(
          height: 44,
          child: Row(
            children: [
              Expanded(child: _reachedInfo()),
              const SizedBox(width: 8),
              view.activeBodyId == body.id ? _hereMarker() : _travelAction(),
            ],
          ),
        );
      case PlanetBodyState.unknown:
        return const SizedBox.shrink();
    }
  }

  Widget _unknownSiteTile(int index) => SizedBox(
    key: Key('star-map-placeholder-${body.id.name}-$index'),
    width: 32,
    height: 32,
    child: CustomPaint(
      foregroundPainter: const MiningDashedRoundedBorderPainter(
        color: Color(0xFF3F5270),
        radius: 8,
        strokeWidth: 1.5,
      ),
      child: const Center(
        child: Text(
          '?',
          style: TextStyle(
            fontFamily: 'Orbitron',
            color: Color(0xFF5D7194),
            fontSize: 13,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    ),
  );

  Widget _requirementChips() {
    final requirements = body.requirements;
    final unmetCount = requirements
        .where((requirement) => !requirement.met)
        .length;
    final metCount = requirements.length - unmetCount;
    final chips = <Widget>[];
    for (var index = 0; index < requirements.length; index++) {
      final requirement = requirements[index];
      final chip = _requirementChip(requirement);
      chips.add(requirement.met ? chip : Expanded(child: chip));
      if (index != requirements.length - 1) {
        chips.add(const SizedBox(width: _requirementChipGap));
      }
    }
    final row = Row(children: chips);
    if (unmetCount == 0) {
      return FittedBox(
        fit: BoxFit.scaleDown,
        alignment: Alignment.centerLeft,
        child: row,
      );
    }
    final minWidth =
        metCount * _requirementMetChipWidth +
        unmetCount * _requirementUnmetChipWidth +
        (requirements.length - 1) * _requirementChipGap;
    return LayoutBuilder(
      builder: (context, constraints) {
        if (!constraints.hasBoundedWidth || constraints.maxWidth >= minWidth) {
          return row;
        }
        final compact = <Widget>[];
        for (var index = 0; index < requirements.length; index++) {
          final requirement = requirements[index];
          final chip = _requirementChip(requirement);
          compact.add(
            requirement.met
                ? chip
                : SizedBox(width: _requirementUnmetChipWidth, child: chip),
          );
          if (index != requirements.length - 1) {
            compact.add(const SizedBox(width: _requirementChipGap));
          }
        }
        return FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Row(mainAxisSize: MainAxisSize.min, children: compact),
        );
      },
    );
  }

  Widget _requirementChip(StarMapRequirementView requirement) {
    final color = requirement.met ? MiningTheme.accent : MiningTheme.gate;
    final leading = switch (requirement.kind) {
      StarMapRequirementKind.mastery => _assetIcon(
        MiningVisuals.cargoIcon,
        Icons.grid_view_rounded,
        MiningTheme.accent,
      ),
      StarMapRequirementKind.surveying => _assetIcon(
        MiningVisuals.surveyingIcon,
        Icons.radar_rounded,
        MiningTheme.accent,
      ),
      StarMapRequirementKind.cash ||
      StarMapRequirementKind.survey => _assetIcon(
        MiningVisuals.cashIcon,
        Icons.monetization_on_rounded,
        MiningTheme.warning,
      ),
    };
    final numbers = switch (requirement.kind) {
      StarMapRequirementKind.mastery || StarMapRequirementKind.surveying =>
        '${requirement.have} / ${requirement.need}',
      StarMapRequirementKind.cash || StarMapRequirementKind.survey =>
        '${groupMiningThousands(requirement.have)} / '
            '${groupMiningThousands(requirement.need)}',
    };
    final name = switch (requirement.kind) {
      StarMapRequirementKind.mastery => 'Mastery',
      StarMapRequirementKind.surveying => 'Surveying',
      StarMapRequirementKind.cash => 'Cash',
      StarMapRequirementKind.survey => 'Survey',
    };
    final Widget content;
    if (requirement.met) {
      content = Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          leading,
          const SizedBox(width: _requirementIconGap),
          const Icon(
            Icons.check,
            color: MiningTheme.accent,
            size: _requirementCheckSize,
          ),
        ],
      );
    } else {
      final fraction = requirement.need <= 0
          ? 1.0
          : (requirement.have / requirement.need).clamp(0.0, 1.0).toDouble();
      final barRow = Row(
        children: [
          leading,
          const SizedBox(width: _requirementIconGap),
          Expanded(
            child: SizedBox(
              height: 5,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: const Color(0xFF22324A),
                  borderRadius: BorderRadius.circular(3),
                ),
                child: FractionallySizedBox(
                  key: Key(
                    'star-map-bar-${body.id.name}-'
                    '${requirement.kind.name}',
                  ),
                  alignment: Alignment.centerLeft,
                  widthFactor: fraction,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: MiningTheme.gate,
                      borderRadius: BorderRadius.circular(3),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      );
      // Wide chips keep the original full-width bar; tight ones scale the
      // leading icon and bar together instead of overflowing the row.
      content = LayoutBuilder(
        builder: (context, constraints) {
          final minWidth =
              _requirementIconSize +
              _requirementIconGap +
              _requirementMinBarWidth;
          if (!constraints.hasBoundedWidth ||
              constraints.maxWidth >= minWidth) {
            return barRow;
          }
          return FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: SizedBox(
              width: minWidth,
              height: constraints.hasBoundedHeight ? constraints.maxHeight : 24,
              child: barRow,
            ),
          );
        },
      );
    }
    return MiningTapChip(
      key: Key('star-map-requirement-${body.id.name}-${requirement.kind.name}'),
      tooltip: numbers,
      semanticLabel: '$name $numbers',
      borderColor: color,
      child: SizedBox(height: 24, child: content),
    );
  }

  Widget _assetIcon(String asset, IconData fallback, Color color) =>
      Image.asset(
        asset,
        width: _requirementIconSize,
        height: _requirementIconSize,
        errorBuilder: (_, _, _) =>
            Icon(fallback, size: _requirementIconSize, color: color),
      );

  String _blockedLabel(String action) {
    if (view.isBusy) return 'Finishing previous action…';
    final reason = body.blockedReason;
    if (reason != null) return '$action. $reason';
    return action;
  }

  Widget _rocketAction() {
    final enabled = body.canAct;
    final cost = body.requirements
        .where((requirement) => requirement.kind == StarMapRequirementKind.cash)
        .map((requirement) => requirement.need)
        .firstOrNull;
    final action =
        'Unlock ${body.name} for ${groupMiningThousands(cost ?? 0)} cash';
    final label = enabled ? action : _blockedLabel(action);
    return _SquareAction(
      buttonKey: Key('mining-star-map-unlock-${body.id.name}'),
      icon: Icons.rocket_launch_rounded,
      enabled: enabled,
      semanticLabel: label,
      onTap: enabled ? () => onUnlock(body.id) : null,
    );
  }

  Widget _travelAction() {
    final enabled = body.canAct;
    final label = enabled
        ? 'Travel to ${body.name}'
        : view.isBusy
        ? 'Finishing previous action…'
        : 'Travel to ${body.name}';
    return _SquareAction(
      buttonKey: Key('mining-star-map-travel-${body.id.name}'),
      icon: Icons.play_arrow_rounded,
      enabled: enabled,
      semanticLabel: label,
      onTap: enabled ? () => onTravel(body.id) : null,
    );
  }

  Widget _hereMarker() => ExcludeSemantics(
    child: Container(
      key: Key('mining-star-map-here-${body.id.name}'),
      width: 52,
      height: 44,
      decoration: BoxDecoration(
        color: const Color(0xFF0F3340),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: MiningTheme.highlight),
      ),
      child: const Icon(
        Icons.location_on_rounded,
        color: MiningTheme.highlight,
        size: 26,
      ),
    ),
  );

  Widget _reachedInfo() => FittedBox(
    fit: BoxFit.scaleDown,
    alignment: Alignment.centerLeft,
    child: Row(
      children: [
        _infoChip(
          key: Key('star-map-sites-${body.id.name}'),
          icon: Icons.grid_view_rounded,
          text: '${body.commissionedCount}/${body.siteCount}',
        ),
        const SizedBox(width: 7),
        _infoChip(
          key: Key('star-map-rate-${body.id.name}'),
          icon: Icons.speed_rounded,
          text: '${body.rate.toStringAsFixed(1)}/s',
        ),
      ],
    ),
  );

  Widget _infoChip({
    required Key key,
    required IconData icon,
    required String text,
  }) => Container(
    key: key,
    constraints: const BoxConstraints(minHeight: 34),
    padding: const EdgeInsets.symmetric(horizontal: 8),
    decoration: BoxDecoration(
      color: const Color(0xB8060A10),
      borderRadius: BorderRadius.circular(10),
      border: Border.all(color: MiningTheme.accent.withAlpha(90)),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, color: MiningTheme.accent, size: 16),
        const SizedBox(width: 6),
        Text(
          text,
          maxLines: 1,
          style: const TextStyle(
            fontFamily: 'Orbitron',
            color: Colors.white70,
            fontSize: 12,
            fontWeight: FontWeight.w700,
          ),
        ),
      ],
    ),
  );
}

class _SquareAction extends StatelessWidget {
  const _SquareAction({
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
