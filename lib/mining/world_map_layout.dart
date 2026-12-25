import 'dart:math' as math;

import 'package:flutter/painting.dart';
import 'package:horologium/mining/mining_content.dart';

/// The equirectangular art's own latitude range: the map crops 78°N..58°S
/// out of the full 90°N..90°S image, which is always 2:1.
const _artTopLatitude = 90.0;
const _artLatitudeRange = 180.0;
const _artAspect = 2.0;

/// Portrait chrome the layout reserves: the Site Deck header band above the
/// map and the navigation bar plus its gap below the slot.
const _portraitHeaderHeight = 180.0;
const _portraitNavReserve = 96.0;
const _portraitSlotMargin = 14.0;

/// Landscape chrome: the 74dp header row and the compact navigation plus its
/// gap. The slot docks bottom-left over the empty South Pacific.
const worldMapLandscapeHeaderHeight = 74.0;
const _landscapeNavReserve = 58.0;
const _landscapeSlotInset = 12.0;
const _landscapeSlotMinWidth = 220.0;
const _landscapeSlotMaxWidth = 300.0;
// Half the safe width reaches the spec's 300dp ceiling by a 600dp window:
// the site sheet's art + name + chips row needs the top of the allowed
// 220–300dp range to keep the blocked reason and the site name readable.
const _landscapeSlotWidthFraction = 0.5;

/// The compact-landscape threshold: the safe width at which the half-width
/// slot reaches its 220dp floor. Below it a width-fitted map leaves the
/// fixed slot covering the low pins, so the map fills the free height and
/// scrolls sideways instead. A square window counts as landscape only
/// under this width.
const _compactLandscapeMaxWidth = 440.0;

/// The one slot under the map holds the next goal at rest and the site sheet
/// once a pin is selected; its fixed height keeps the map from moving.
/// 64dp plus 40dp per text-scale step: 104 at 1.0, 116 at 1.3.
double worldMapSlotHeight(TextScaler textScaler) =>
    64 + 40 * (textScaler.scale(12) / 12);

/// Whether a window uses the world map's landscape orientation: wider than
/// tall, or a narrow square — safe width at most
/// [_compactLandscapeMaxWidth] — that the map-capable home surfaces share
/// so the Map/Sites toggle never changes header or navigation families.
bool worldMapUsesLandscape(Size size, EdgeInsets padding) {
  final safeWidth = size.width - padding.left - padding.right;
  return size.width > size.height ||
      (size.width == size.height && safeWidth <= _compactLandscapeMaxWidth);
}

/// Everything the world map screen and the shell's message panel need to
/// place the map, its pins and the shared slot, computed once from the
/// viewport, the safe area and the text scale.
class WorldMapLayout {
  const WorldMapLayout({
    required this.landscape,
    required this.map,
    required this.image,
    required this.slot,
    required this.pinSize,
  });

  final bool landscape;

  /// The visible map window in viewport coordinates: the clip, and the
  /// scroll viewport in portrait.
  final Rect map;

  /// The full 2:1 equirectangular art in map-local coordinates — its origin
  /// is [map]'s top-left. It reaches above and below the crop so the visible
  /// band is exactly 78°N..58°S.
  final Rect image;

  /// The shared slot under the map, in viewport coordinates.
  final Rect slot;

  /// Pin diameter: 8% of the map height, capped at 30dp; the tap target is
  /// always 44dp.
  final double pinSize;
}

/// The pure layout shared by the world map screen and the shell's message
/// panel, the same role [starMapSheetRect] plays for the Star map.
WorldMapLayout worldMapLayout(
  Size size,
  EdgeInsets padding,
  TextScaler textScaler,
) {
  final safeWidth = size.width - padding.left - padding.right;
  final landscape = worldMapUsesLandscape(size, padding);
  final slotHeight = worldMapSlotHeight(textScaler);
  final Rect map;
  final Rect slot;
  if (!landscape) {
    final slotBottom = size.height - padding.bottom - _portraitNavReserve;
    slot = Rect.fromLTWH(
      padding.left + _portraitSlotMargin,
      slotBottom - slotHeight,
      size.width - padding.left - padding.right - _portraitSlotMargin * 2,
      slotHeight,
    );
    final mapTop = padding.top + _portraitHeaderHeight;
    map = Rect.fromLTRB(
      padding.left,
      mapTop,
      size.width - padding.right,
      math.max(mapTop, slot.top),
    );
  } else {
    final headerBottom = padding.top + worldMapLandscapeHeaderHeight;
    final navTop = size.height - padding.bottom - _landscapeNavReserve;
    final freeHeight = math.max(0.0, navTop - headerBottom);
    // All longitudes fit: the height is whichever limit binds first, and a
    // width-limited map centres in the free height while the slot stays put.
    // Compact windows are the exception: filling the free height makes the
    // 2:1 art wider than the window, so the existing horizontal scroll view
    // scrolls it and every pin stays reachable instead of sitting under
    // the fixed slot.
    final mapHeight = safeWidth <= _compactLandscapeMaxWidth
        ? freeHeight
        : math.min(
            freeHeight,
            safeWidth *
                (worldMapMaxLatitude - worldMapMinLatitude) /
                (worldMapMaxLongitude - worldMapMinLongitude),
          );
    map = Rect.fromLTWH(
      padding.left,
      headerBottom + math.max(0.0, (freeHeight - mapHeight) / 2),
      safeWidth,
      mapHeight,
    );
    slot = Rect.fromLTWH(
      padding.left + _landscapeSlotInset,
      navTop - slotHeight,
      (safeWidth * _landscapeSlotWidthFraction).clamp(
        _landscapeSlotMinWidth,
        _landscapeSlotMaxWidth,
      ),
      slotHeight,
    );
  }

  return _assemble(landscape: landscape, map: map, slot: slot);
}

/// The layout's slot-free band: the map window clipped to
/// `min(map.bottom, slot.top)`. Portrait's slot already ends the map, so the
/// layout returns unchanged; in landscape the slot docks over the map's
/// bottom-left corner and the band ends at the slot's top edge.
///
/// This is a bounds helper for overlays that must stay clear of the slot —
/// like the shell's message panel — NOT a render projection: the screen
/// paints the full [worldMapLayout] and lets the slot's opaque panel cover
/// whatever it overlaps, so the image and pins keep their spec geometry.
WorldMapLayout worldMapCanvasLayout(WorldMapLayout layout) {
  final bottom = math.min(layout.map.bottom, layout.slot.top);
  final height = math.max(0.0, bottom - layout.map.top);
  if (height >= layout.map.height) return layout;
  return _assemble(
    landscape: layout.landscape,
    map: Rect.fromLTRB(
      layout.map.left,
      layout.map.top,
      layout.map.right,
      layout.map.top + height,
    ),
    slot: layout.slot,
  );
}

/// Fills in the image rectangle and pin size for a map window: the full
/// 2:1 art reaches above and below the 78°N..58°S crop, right-aligned in
/// landscape so the slot owns the empty South Pacific on the left.
WorldMapLayout _assemble({
  required bool landscape,
  required Rect map,
  required Rect slot,
}) {
  final imageHeight =
      map.height *
      _artLatitudeRange /
      (worldMapMaxLatitude - worldMapMinLatitude);
  final imageWidth = imageHeight * _artAspect;
  final imageLeft = landscape
      ? math.max(0.0, map.width - imageWidth)
      : math.max(0.0, (map.width - imageWidth) / 2);
  return WorldMapLayout(
    landscape: landscape,
    map: map,
    image: Rect.fromLTWH(
      imageLeft,
      // The art's 90°N edge sits (90 - 78) / 180 of its height above the
      // map's 78°N top edge.
      -(_artTopLatitude - worldMapMaxLatitude) /
          _artLatitudeRange *
          imageHeight,
      imageWidth,
      imageHeight,
    ),
    slot: slot,
    pinSize: math.min(map.height * 0.08, 30),
  );
}

/// A site's pin centre in map-local coordinates: longitude across the image,
/// latitude down the visible crop. Shares the layout's image rectangle, so
/// pins and art cannot drift apart.
Offset worldMapPinOffset(MiningSiteLocation location, WorldMapLayout layout) =>
    Offset(
      layout.image.left +
          layout.image.width *
              (location.lon - worldMapMinLongitude) /
              (worldMapMaxLongitude - worldMapMinLongitude),
      layout.map.height *
          (worldMapMaxLatitude - location.lat) /
          (worldMapMaxLatitude - worldMapMinLatitude),
    );
