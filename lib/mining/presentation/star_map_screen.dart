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
const double _sheetPortraitMargin = 10;
const double _sheetPortraitBottomGap = 8;
const double _sheetLandscapeRightMargin = 12;
const double _sheetLandscapeGap = 6;
const double _sheetLandscapeMaxWidth = 320;
const double _sheetLandscapeWidthFraction = .42;
const double _sheetLandscapeTop = 72;
const double _canvasMinHeight = 240;
const double _portraitCanvasTop = 112;
const double _landscapeCanvasTop = 56;

double _textScale(TextScaler textScaler) => textScaler.scale(12) / 12;

/// The one sheet-slot rectangle shared by the Star map screen and the shell's
/// result-panel bounds. The slot height is fixed per text scale so selecting a
/// body never moves the map.
Rect starMapSheetRect(Size size, EdgeInsets padding, TextScaler textScaler) {
  final landscape = size.width > size.height;
  final height = _sheetBaseHeight * _textScale(textScaler);
  if (!landscape) {
    final bottom =
        size.height -
        padding.bottom -
        MiningNavigationBar.height -
        _sheetPortraitBottomGap;
    final width =
        size.width - padding.left - padding.right - _sheetPortraitMargin * 2;
    return Rect.fromLTWH(
      padding.left + _sheetPortraitMargin,
      bottom - height,
      math.max(0, width),
      height,
    );
  }
  final usableWidth = size.width - padding.left - padding.right;
  final width = math.min(
    _sheetLandscapeMaxWidth,
    usableWidth * _sheetLandscapeWidthFraction,
  );
  final navTop = size.height - padding.bottom - MiningNavigationBar.height;
  final top = math.max(
    padding.top,
    math.min(padding.top + _sheetLandscapeTop, navTop - height - 8),
  );
  return Rect.fromLTWH(
    size.width - padding.right - _sheetLandscapeRightMargin - width,
    top,
    width,
    height,
  );
}

/// The map canvas rectangle: between the HUD/title band and the sheet/nav.
Rect starMapCanvasRect(Size size, EdgeInsets padding, TextScaler textScaler) {
  final landscape = size.width > size.height;
  final sheet = starMapSheetRect(size, padding, textScaler);
  final navTop = size.height - padding.bottom - MiningNavigationBar.height;
  if (!landscape) {
    final top = padding.top + _portraitCanvasTop;
    return Rect.fromLTRB(
      padding.left,
      top,
      size.width - padding.right,
      math.max(top, sheet.top),
    );
  }
  final top = padding.top + _landscapeCanvasTop;
  return Rect.fromLTRB(
    padding.left,
    top,
    math.max(padding.left, sheet.left - _sheetLandscapeGap),
    math.max(top, navTop),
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

  Widget _buildScreen(BuildContext context, MediaQueryData media, Size size) {
    final padding = media.padding;
    final textScaler = media.textScaler;
    final landscape = size.width > size.height;
    final sheetRect = starMapSheetRect(size, padding, textScaler);
    final canvasRect = starMapCanvasRect(size, padding, textScaler);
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
          Positioned(
            left: canvasRect.left,
            top: canvasRect.top,
            width: math.max(0, canvasRect.width),
            height: math.max(0, canvasRect.height),
            child: SingleChildScrollView(
              key: const Key('star-map-scroll'),
              child: _StarMapCanvas(
                view: view,
                content: widget.content,
                selectedBodyId: effectiveSelectedId,
                landscape: landscape,
                textScaler: textScaler,
                width: math.max(0, canvasRect.width),
                availableHeight: math.max(0, canvasRect.height),
                onSelect: (id) => setState(() => _selectedBodyId = id),
              ),
            ),
          ),
          if (landscape)
            _landscapeHud(context, view)
          else ...[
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
            Positioned(
              left: padding.left + 16,
              top: padding.top + 112,
              child: _MapTitle(view: view),
            ),
            if (view.isRelaunchUnlocked)
              Positioned(
                left: padding.left + 14,
                top: padding.top + 138,
                child: _relaunchPill(view),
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
              onSurvey: widget.onSurvey,
              onUnlock: widget.onUnlock,
              onTravel: widget.onTravel,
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

  Widget _landscapeHud(BuildContext context, StarMapView view) {
    final padding = MediaQuery.paddingOf(context);
    return Positioned(
      left: padding.left,
      right: padding.right + 12,
      top: padding.top + 6,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: MiningCashChip(cash: widget.cash),
          ),
          const SizedBox(width: 12),
          Padding(
            padding: const EdgeInsets.only(top: 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _MapTitle(view: view),
                if (view.isRelaunchUnlocked) ...[
                  const SizedBox(height: 8),
                  _relaunchPill(view),
                ],
              ],
            ),
          ),
          const Spacer(),
          MiningCargoGauge(
            cargo: widget.cargo,
            capacity: widget.capacity,
            projectedValue: widget.projectedValue,
            size: 58,
          ),
        ],
      ),
    );
  }

  Widget _relaunchPill(StarMapView view) {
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
        onTap: enabled ? widget.onRelaunch : null,
        backgroundColor: MiningTheme.highlight,
        foregroundColor: const Color(0xFF04121A),
      ),
    );
  }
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
    final contentHeight = math.max(_canvasMinHeight, availableHeight);
    final scale = _textScale(textScaler);
    final discSize = contentHeight > 330 ? 60.0 : 44.0;
    final topInset = landscape ? 22.0 : 42.0;
    final lineHeight = 11 * 1.2 * scale;
    final bottomInset = discSize + 18 + 2 * lineHeight;
    final span = math.max(0.0, contentHeight - topInset - bottomInset);
    final insetX = math.min(50 * scale, width * .3);
    final labelWidth = 96 * scale;
    final usableWidth = math.max(0.0, width - 2 * insetX);
    final centers = <MiningPlanetId, Offset>{};
    for (final body in view.bodies) {
      centers[body.id] = Offset(
        insetX + body.position.dx * usableWidth,
        topInset + body.position.dy * span + discSize / 2,
      );
    }
    return SizedBox(
      width: width,
      height: contentHeight,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned.fill(
            child: CustomPaint(
              key: const Key('star-map-routes'),
              painter: _StarMapRoutePainter(
                routes: view.routes,
                centers: centers,
              ),
            ),
          ),
          for (final body in view.bodies)
            Positioned(
              left: centers[body.id]!.dx - labelWidth / 2,
              top: centers[body.id]!.dy - discSize / 2 - 21,
              width: labelWidth,
              child: _BodyNode(
                body: body,
                content: content,
                active: view.activeBodyId == body.id,
                selected: selectedBodyId == body.id,
                discSize: discSize,
                labelWidth: labelWidth,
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
    required this.onSelect,
  });

  final StarMapBodyView body;
  final MiningContentRegistry content;
  final bool active;
  final bool selected;
  final double discSize;
  final double labelWidth;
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
      child: Column(
        mainAxisSize: MainAxisSize.max,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [_header(), const SizedBox(height: 9), _footer()],
      ),
    );
  }

  Widget _header() {
    final detected = body.state == PlanetBodyState.detected;
    final art = Image.asset(
      content.planet(body.id).planetAsset,
      width: 42,
      height: 42,
      fit: BoxFit.contain,
      errorBuilder: (_, _, _) =>
          const Icon(Icons.public_rounded, color: Colors.white24, size: 36),
    );
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 44),
      child: Row(
        children: [
          if (detected)
            ColorFiltered(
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
          else
            art,
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              body.name,
              key: const Key('star-map-sheet-title'),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontFamily: 'Orbitron',
                fontSize: 15,
                fontWeight: FontWeight.w700,
                height: 1.15,
                color: detected ? const Color(0xFFC6D2E2) : Colors.white,
              ),
            ),
          ),
          const SizedBox(width: 8),
          if (detected) _surveyPill() else _resourceTiles(),
        ],
      ),
    );
  }

  Widget _surveyPill() {
    final cost = body.requirements
        .firstWhere(
          (requirement) => requirement.kind == StarMapRequirementKind.survey,
        )
        .need;
    final enabled = body.canAct;
    final foreground = enabled
        ? const Color(0xFF04121A)
        : MiningTheme.secondaryText;
    final label = enabled
        ? 'Survey ${body.name} for ${formatMiningCash(cost)} cash'
        : body.blockedReason ??
              (view.isBusy
                  ? 'Finishing previous action…'
                  : 'Survey ${body.name} for ${formatMiningCash(cost)} cash');
    return MiningActionPill(
      buttonKey: Key('mining-star-map-survey-${body.id.name}'),
      icons: [Icon(Icons.radar_rounded, size: 15, color: foreground)],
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

  Widget _footer() {
    switch (body.state) {
      case PlanetBodyState.detected:
        return SizedBox(
          height: 44,
          child: Row(
            children: [
              for (var index = 0; index < body.siteCount; index++) ...[
                _unknownSiteTile(index),
                if (index != body.siteCount - 1) const SizedBox(width: 7),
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
    final anyShort = requirements.any((requirement) => !requirement.met);
    final chips = <Widget>[];
    for (var index = 0; index < requirements.length; index++) {
      final requirement = requirements[index];
      final chip = _requirementChip(requirement);
      chips.add(requirement.met ? chip : Expanded(child: chip));
      if (index != requirements.length - 1) {
        chips.add(const SizedBox(width: 7));
      }
    }
    final row = Row(children: chips);
    if (anyShort) return row;
    return FittedBox(
      fit: BoxFit.scaleDown,
      alignment: Alignment.centerLeft,
      child: row,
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
          const SizedBox(width: 7),
          const Icon(Icons.check, color: MiningTheme.accent, size: 18),
        ],
      );
    } else {
      final fraction = requirement.need <= 0
          ? 1.0
          : (requirement.have / requirement.need).clamp(0.0, 1.0).toDouble();
      content = Row(
        children: [
          leading,
          const SizedBox(width: 7),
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
        width: 16,
        height: 16,
        errorBuilder: (_, _, _) => Icon(fallback, size: 16, color: color),
      );

  Widget _rocketAction() {
    final enabled = body.canAct;
    final cost = body.requirements
        .where((requirement) => requirement.kind == StarMapRequirementKind.cash)
        .map((requirement) => requirement.need)
        .firstOrNull;
    final label = enabled
        ? 'Unlock ${body.name} for ${formatMiningCash(cost ?? 0)} cash'
        : body.blockedReason ??
              (view.isBusy
                  ? 'Finishing previous action…'
                  : 'Unlock ${body.name}');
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

  Widget _reachedInfo() => Row(
    children: [
      Flexible(
        child: _infoChip(
          key: Key('star-map-sites-${body.id.name}'),
          icon: Icons.grid_view_rounded,
          text: '${body.commissionedCount}/${body.siteCount}',
        ),
      ),
      const SizedBox(width: 7),
      Flexible(
        child: _infoChip(
          key: Key('star-map-rate-${body.id.name}'),
          icon: Icons.speed_rounded,
          text: '${body.rate.toStringAsFixed(1)}/s',
        ),
      ),
    ],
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
        Flexible(
          child: Text(
            text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontFamily: 'Orbitron',
              color: Colors.white70,
              fontSize: 12,
              fontWeight: FontWeight.w700,
            ),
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
