import "package:flutter/widgets.dart";

/// Visual identity for a nearby experience: the app's mark, the palette its
/// particles and the top-edge light use, and the background.
@immutable
class NearbyBrand {
  const NearbyBrand({
    required this.palette,
    required this.background,
    required this.glow,
    this.logo,
    this.logoPackage,
    this.darkTones = const [Color(0xFF5E5470), Color(0xFF4F4660)],
    this.success = const Color(0xFF34C77B),
  });

  /// Asset path of the app's mark: a PNG with a transparent background,
  /// trimmed to the mark. It is shown whole, and the particles form it and
  /// dissolve from it.
  final String? logo;

  /// Package that bundles [logo], if any.
  final String? logoPackage;

  /// Usually the three brand colors. The particle cloud and the top-edge
  /// light blend them.
  final List<Color> palette;
  final Color background;
  final Color glow;
  final Color success;

  /// Colors for particles taken from very dark parts of the mark, which would
  /// not be visible on a dark background.
  final List<Color> darkTones;

  /// The asset key to load [logo] with.
  String? get logoKey =>
      logo == null ? null : (logoPackage == null ? logo : "packages/$logoPackage/$logo");

  /// A neutral brand built from one accent color, without a mark.
  factory NearbyBrand.neutral(Color accent) => NearbyBrand(
        palette: [accent, Color.lerp(accent, const Color(0xFFFFFFFF), 0.4)!, accent],
        background: const Color(0xFF0A0B10),
        glow: accent,
      );
}
