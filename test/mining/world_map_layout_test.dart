import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:horologium/mining/world_map_layout.dart';

void main() {
  group('portrait', () {
    test('360x640 with a status bar matches the measured spec row', () {
      final layout = worldMapLayout(
        const Size(360, 640),
        const EdgeInsets.only(top: 24),
        TextScaler.linear(1),
      );

      expect(layout.landscape, isFalse);
      // Header bottom at safe-top + 180; slot top at 640 - 96 - 104.
      expect(layout.map, const Rect.fromLTWH(0, 204, 360, 236));
      expect(layout.slot, const Rect.fromLTWH(14, 440, 332, 104));
      expect(layout.slot.bottom, lessThanOrEqualTo(640 - 88));
      expect(layout.pinSize, closeTo(0.08 * 236, 1e-9));
      // The 2:1 art covering 90N..90S is 180/136 of the map height tall.
      expect(layout.image.width, closeTo(360 / 136 * 236, 1e-6));
      expect(layout.image.height, closeTo(180 / 136 * 236, 1e-6));
      expect(layout.image.top, closeTo(-12 / 136 * 236, 1e-6));
    });

    test('390x844 and 430x932 keep the same chrome math', () {
      for (final (size, top, bottom, mapHeight) in [
        (const Size(390, 844), 47.0, 34.0, 383.0),
        (const Size(430, 932), 59.0, 34.0, 459.0),
      ]) {
        final layout = worldMapLayout(
          size,
          EdgeInsets.only(top: top, bottom: bottom),
          TextScaler.linear(1),
        );
        final slotBottom = size.height - bottom - 96;
        expect(
          layout.slot,
          Rect.fromLTWH(14, slotBottom - 104, size.width - 28, 104),
        );
        expect(layout.map.top, top + 180);
        expect(layout.map.height, mapHeight);
        expect(layout.map.bottom, layout.slot.top);
        expect(layout.pinSize, 30);
      }
    });

    test('slot height grows with text scale', () {
      final layout = worldMapLayout(
        const Size(390, 844),
        const EdgeInsets.only(top: 47, bottom: 34),
        TextScaler.linear(1.3),
      );
      expect(layout.slot.height, 116);
      // A taller slot lifts the map's bottom edge; the header edge is fixed.
      expect(layout.map.height, 371);
      expect(layout.map.bottom, layout.slot.top);
    });
  });

  group('landscape', () {
    test('874x402 with side insets matches the measured spec row', () {
      final layout = worldMapLayout(
        const Size(874, 402),
        const EdgeInsets.only(left: 59, right: 59, bottom: 21),
        TextScaler.linear(1),
      );

      expect(layout.landscape, isTrue);
      // Free height: 402 - 21 - 74 header - 58 nav reserve = 249, the
      // height limit (756 * 136 / 360 = 285.6 is wider).
      expect(layout.map.height, 249);
      expect(layout.map.width, 756);
      expect(layout.map.top, 74);
      expect(layout.map.bottom, 74 + 249);
      expect(layout.slot.height, 104);
      expect(layout.slot.bottom, 402 - 21 - 58);
      expect(layout.slot.left, 59 + 12);
      expect(layout.slot.width, greaterThanOrEqualTo(220));
      expect(layout.slot.width, lessThanOrEqualTo(300));
      expect(layout.pinSize, closeTo(0.08 * 249, 1e-9));
      // Height-limited: the image is narrower than the safe width and hugs
      // the map's right edge.
      expect(layout.image.width, closeTo(360 / 136 * 249, 1e-6));
      expect(layout.image.right, layout.map.width);
      expect(layout.image.left, greaterThan(0));
    });

    test('wide windows are width-limited and centre the map vertically', () {
      final layout = worldMapLayout(
        const Size(1024, 768),
        EdgeInsets.zero,
        TextScaler.linear(1),
      );

      expect(layout.landscape, isTrue);
      // Width limit: 1024 * 136 / 360 = 387.02 inside a 636 free height.
      expect(layout.map.height, closeTo(1024 * 136 / 360, 1e-6));
      expect(layout.map.width, 1024);
      expect(layout.map.top, closeTo(74 + (636 - 1024 * 136 / 360) / 2, 1e-6));
      expect(layout.image.width, layout.map.width);
      expect(layout.image.left, 0);
      expect(layout.image.right, layout.map.width);
    });

    test('600x500 is width-limited too', () {
      final layout = worldMapLayout(
        const Size(600, 500),
        EdgeInsets.zero,
        TextScaler.linear(1),
      );

      expect(layout.map.height, closeTo(600 * 136 / 360, 1e-6));
      expect(layout.image.width, layout.map.width);
      expect(layout.map.top, greaterThan(74));
      expect(layout.slot.bottom, 500 - 58);
    });

    test('640x360 stays inside its free height', () {
      final layout = worldMapLayout(
        const Size(640, 360),
        EdgeInsets.zero,
        TextScaler.linear(1),
      );

      expect(layout.map.height, 228);
      expect(layout.map.top, 74);
      expect(layout.map.bottom, 302);
      expect(layout.image.width, closeTo(360 / 136 * 228, 1e-6));
      expect(layout.image.right, layout.map.width);
    });

    test('the slot uses the spec\'s wider range for the site sheet', () {
      // Half the safe width reaches the 300dp ceiling by a 600dp window:
      // the sheet's art + name + chips row needs the top of the allowed
      // 220–300dp range, and today's pins all sit east of or above the
      // docked slot so the wider panel covers only the empty Pacific.
      for (final size in [
        const Size(600, 500),
        const Size(640, 360),
        const Size(874, 402),
        const Size(1024, 768),
      ]) {
        final padding = size.width == 874
            ? const EdgeInsets.only(left: 59, right: 59, bottom: 21)
            : EdgeInsets.zero;
        final layout = worldMapLayout(size, padding, TextScaler.linear(1));
        expect(layout.slot.width, 300, reason: '${size.width}x${size.height}');
      }
      // Narrower windows still scale: 480 safe width halves to 240.
      final narrow = worldMapLayout(
        const Size(480, 320),
        EdgeInsets.zero,
        TextScaler.linear(1),
      );
      expect(narrow.slot.width, 240);
    });
  });

  group('pin positions', () {
    test('lon/lat land on the spec formula inside the image', () {
      final layout = worldMapLayout(
        const Size(430, 932),
        const EdgeInsets.only(top: 59, bottom: 34),
        TextScaler.linear(1),
      );

      final pin = worldMapPinOffset(const (lon: 64.6, lat: 41.5), layout);
      expect(
        pin.dx,
        closeTo(
          layout.image.left + layout.image.width * (64.6 + 180) / 360,
          1e-6,
        ),
      );
      expect(pin.dy, closeTo(layout.map.height * (78 - 41.5) / 136, 1e-6));
    });

    test('longitude edges reach the image edges', () {
      final layout = worldMapLayout(
        const Size(874, 402),
        const EdgeInsets.only(left: 59, right: 59, bottom: 21),
        TextScaler.linear(1),
      );

      final west = worldMapPinOffset(const (lon: -180, lat: 0), layout);
      final east = worldMapPinOffset(const (lon: 180, lat: 0), layout);
      expect(west.dx, layout.image.left);
      expect(east.dx, layout.image.right);
      expect(west.dy, layout.map.height * 78 / 136);
    });
  });

  group('canvas band', () {
    test('landscape clips the map window to the band clear of the slot', () {
      final layout = worldMapLayout(
        const Size(640, 360),
        EdgeInsets.zero,
        TextScaler.linear(1),
      );
      final canvas = worldMapCanvasLayout(layout);

      // The band is a bounds helper for overlays (the shell's message
      // panel): it ends at the slot's top edge but keeps the full map's
      // width and top.
      expect(canvas.map.left, layout.map.left);
      expect(canvas.map.top, layout.map.top);
      expect(canvas.map.right, layout.map.right);
      expect(canvas.map.bottom, layout.slot.top);
      expect(canvas.map.height, lessThan(layout.map.height));
      // The slot and the full projection are untouched.
      expect(canvas.slot, layout.slot);
      expect(canvas.image, isNot(layout.image));
    });

    test('portrait returns the layout unchanged', () {
      final layout = worldMapLayout(
        const Size(430, 932),
        const EdgeInsets.only(top: 59, bottom: 34),
        TextScaler.linear(1),
      );

      final canvas = worldMapCanvasLayout(layout);
      expect(canvas.map, layout.map);
      expect(canvas.image, layout.image);
      expect(canvas.slot, layout.slot);
      expect(canvas.pinSize, layout.pinSize);
    });
  });
}
