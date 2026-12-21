import "dart:math" as math;
import "dart:typed_data";
import "dart:ui" as ui;

import "package:cake_nearby/src/ui/nearby_brand.dart";
import "package:flutter/services.dart";

/// A brand's mark ready to draw, with the particles that form it: their
/// positions inside the mark (0..1 of its width and height) and colors.
class NearbyArt {
  NearbyArt._(this.image, this.points, this.colors);

  final ui.Image image;
  final Float32List points;
  final Int32List colors;

  /// Particles per mark.
  static const particles = 3400;

  double get aspect => image.width / image.height;

  /// Loads the mark of [brand]. Returns null when the brand has no mark or it
  /// cannot be decoded; the experience then shows the cloud without a mark.
  static Future<NearbyArt?> load(NearbyBrand brand, {AssetBundle? bundle}) async {
    final key = brand.logoKey;
    if (key == null) return null;
    ui.Codec? codec;
    ui.Image? decoded;
    try {
      final data = await (bundle ?? rootBundle).load(key);
      codec = await ui.instantiateImageCodec(Uint8List.sublistView(data), targetHeight: 384);
      final image = (await codec.getNextFrame()).image;
      decoded = image;
      final pixels = await image.toByteData(format: ui.ImageByteFormat.rawStraightRgba);
      if (pixels == null) return null;
      final w = image.width;
      final h = image.height;
      final random = math.Random(key.hashCode);
      final points = Float32List(particles * 2);
      final colors = Int32List(particles);
      var n = 0;
      var attempts = 0;
      while (n < particles && attempts++ < particles * 400) {
        final x = random.nextInt(w);
        final y = random.nextInt(h);
        final i = (y * w + x) * 4;
        if (pixels.getUint8(i + 3) < 200) continue;
        final r = pixels.getUint8(i);
        final g = pixels.getUint8(i + 1);
        final b = pixels.getUint8(i + 2);
        final dark = r * .3 + g * .59 + b * .11 < 70;
        final color = dark
            ? brand.darkTones[n % brand.darkTones.length].toARGB32()
            : 0xFF000000 | (r << 16) | (g << 8) | b;
        points[n * 2] = (x + .5) / w;
        points[n * 2 + 1] = (y + .5) / h;
        colors[n] = color;
        n++;
      }
      if (n < particles) return null;
      decoded = null; // Image ownership transfers to the caller.
      return NearbyArt._(image, points, colors);
    } catch (_) {
      return null;
    } finally {
      codec?.dispose();
      decoded?.dispose();
    }
  }
}
