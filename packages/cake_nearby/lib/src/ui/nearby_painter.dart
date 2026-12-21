import "dart:math" as math;
import "dart:typed_data";
import "dart:ui" as ui;

import "package:cake_nearby/src/ui/nearby_art.dart";
import "package:cake_nearby/src/ui/nearby_brand.dart";
import "package:flutter/material.dart";

/// Timing of the particle choreography, in seconds.
abstract final class NearbyMotion {
  /// After the other phone is found: when the cloud starts to form the mark,
  /// how long each particle flies, and the spread of their departures.
  static const formDelay = .25;

  /// After the other phone is found: when the cloud starts to form the mark,
  /// how long each particle flies, and the spread of their departures.
  static const flight = .95;

  /// After the other phone is found: when the cloud starts to form the mark,
  /// how long each particle flies, and the spread of their departures.
  static const formSpread = .9;

  /// After the exchange starts: when the mark starts to dissolve, how long
  /// the cut takes to cross it, and when the last particle has left.
  static const dissolveAt = .1;

  /// After the exchange starts: when the mark starts to dissolve, how long
  /// the cut takes to cross it, and when the last particle has left.
  static const dissolve = .9;

  /// After the exchange starts: when the mark starts to dissolve, how long
  /// the cut takes to cross it, and when the last particle has left.
  static const outTotal = 2.1;

  /// Arrival of the other app's mark: fall time and spread of the particles.
  static const fall = .95;

  /// Arrival of the other app's mark: fall time and spread of the particles.
  static const fallSpread = .45;

  /// When the formed mark is fully visible after the other phone is found.
  static const formed = formDelay + flight + formSpread + .2;

  /// While waiting for the touch, the mark hops towards the top edge once
  /// per period; the haptic heartbeat fires at take-off.
  static const hopPeriod = 1.8;

  /// While waiting for the touch, the mark hops towards the top edge once
  /// per period; the haptic heartbeat fires at take-off.
  static const hopTakeOff = .1;
}

/// The hop while waiting for the touch, at [phase] 0..1 of a period:
/// vertical offset in units of the mark height, and horizontal and vertical
/// scale. A crouch, a stretched leap up, a fall and a small landing squash.
({double dy, double sx, double sy}) nearbyHop(double phase) {
  if (phase < .1) {
    final k = math.sin(phase / .1 * math.pi / 2);
    return (dy: 0, sx: 1 + .06 * k, sy: 1 - .08 * k);
  }
  if (phase < .38) {
    final q = (phase - .1) / .28;
    return (dy: -.2 * _easeOut(q), sx: 1.06 - .1 * q, sy: .92 + .14 * q - .06 * q * q);
  }
  if (phase < .62) {
    final q = (phase - .38) / .24;
    return (dy: -.2 * (1 - q * q), sx: .96 + .04 * q, sy: 1.0);
  }
  if (phase < .74) {
    final k = math.sin((phase - .62) / .12 * math.pi);
    return (dy: 0, sx: 1 + .04 * k, sy: 1 - .05 * k);
  }
  return (dy: 0, sx: 1, sy: 1);
}

/// Inputs of [NearbyPainter], sampled once per frame.
@immutable
class NearbyVisuals {
  const NearbyVisuals({
    required this.time,
    required this.lift,
    required this.failure,
    required this.edge,
    required this.beat,
    required this.reduceMotion,
    this.formAt,
    this.touchAt,
    this.outAt,
    this.inAt,
  });

  /// Seconds since the experience opened.
  final double time;

  /// When the mark started forming, the phones touched, this app's mark
  /// started to leave, and the other app's mark started to arrive.
  final double? formAt, touchAt, outAt, inAt;

  /// 0..1: the mark moved up for the code; failure; top-edge light; heartbeat.
  final double lift, failure, edge, beat;
  final bool reduceMotion;
}

/// The particles of one mark: a cloud on a sphere that forms the mark, and
/// the same particles leaving or arriving during the exchange. Built once;
/// the draw buffers are reused every frame.
class NearbyCloud {
  NearbyCloud(this.art, NearbyBrand brand, int seed)
      : _sphere = Float32List(NearbyArt.particles * 4),
        _noise = Float32List(NearbyArt.particles * 3),
        _tint = Int32List(NearbyArt.particles),
        _delay = Float32List(NearbyArt.particles * 2),
        _rst = Float32List(NearbyArt.particles * 4),
        _rects = Float32List(NearbyArt.particles * 4),
        _colors = Int32List(NearbyArt.particles) {
    final r = math.Random(seed);
    final palette = brand.palette;
    final blend = <int>[];
    for (var i = 0; i < 18; i++) {
      final f = i / 18 * palette.length;
      final j = f.floor() % palette.length;
      blend.add(
          Color.lerp(palette[j], palette[(j + 1) % palette.length], f - f.floor())!.toARGB32());
    }
    for (var i = 0; i < NearbyArt.particles; i++) {
      final u = r.nextDouble() * 2 - 1;
      final th = r.nextDouble() * math.pi * 2;
      final q = math.sqrt(1 - u * u);
      final g = (r.nextDouble() + r.nextDouble() + r.nextDouble()) / 3 - .5;
      final rr = 1 - g.abs() * .22 - (r.nextDouble() < .07 ? r.nextDouble() * .5 : 0);
      _sphere
        ..[i * 4] = q * math.cos(th)
        ..[i * 4 + 1] = u
        ..[i * 4 + 2] = q * math.sin(th)
        ..[i * 4 + 3] = rr;
      _noise
        ..[i * 3] = r.nextDouble() * math.pi * 2
        ..[i * 3 + 1] = r.nextDouble() * math.pi * 2
        ..[i * 3 + 2] = .6 + r.nextDouble() * .9;
      final angle = math.atan2(u, q * math.cos(th)) / (math.pi * 2) + .5;
      _tint[i] =
          r.nextDouble() < .06 ? 0xFFFFF4E8 : blend[(angle * blend.length).floor() % blend.length];
      _delay
        ..[i * 2] = r.nextDouble() * NearbyMotion.formSpread
        ..[i * 2 + 1] = r.nextDouble() * NearbyMotion.fallSpread;
      _rects
        ..[i * 4] = 0
        ..[i * 4 + 1] = 0
        ..[i * 4 + 2] = _dot
        ..[i * 4 + 3] = _dot;
    }
  }

  final NearbyArt? art;
  final Float32List _sphere;
  final Float32List _noise;
  final Float32List _delay;
  final Float32List _rst;
  final Float32List _rects;
  final Int32List _tint;
  final Int32List _colors;
  int _count = 0;

  static const _dot = 4.0;
  static ui.Image? _sprite;
  static ui.Image get _spriteImage {
    final existing = _sprite;
    if (existing != null) return existing;
    final recorder = ui.PictureRecorder();
    Canvas(recorder).drawRect(const Rect.fromLTWH(0, 0, _dot, _dot), Paint()..color = Colors.white);
    return _sprite = recorder.endRecording().toImageSync(_dot.toInt(), _dot.toInt());
  }

  void _begin() => _count = 0;

  void _add(double x, double y, double size, int rgb, double alpha) {
    if (alpha <= 0.004) return;
    final i = _count++;
    final s = size / _dot;
    _rst
      ..[i * 4] = s
      ..[i * 4 + 1] = 0
      ..[i * 4 + 2] = x - size / 2
      ..[i * 4 + 3] = y - size / 2;
    _colors[i] = ((alpha.clamp(0.0, 1.0) * 255).round() << 24) | (rgb & 0xFFFFFF);
  }

  void _flush(Canvas canvas, BlendMode mode) {
    if (_count == 0) return;
    canvas.drawRawAtlas(
      _spriteImage,
      Float32List.sublistView(_rst, 0, _count * 4),
      Float32List.sublistView(_rects, 0, _count * 4),
      Int32List.sublistView(_colors, 0, _count),
      BlendMode.modulate,
      null,
      Paint()..blendMode = mode,
    );
  }
}

double _clamp(double x) => x.clamp(0.0, 1.0);
double _smooth(double x) {
  x = _clamp(x);
  return x * x * (3 - 2 * x);
}

double _easeOut(double x) => 1 - math.pow(1 - _clamp(x), 3).toDouble();
double _easeInOut(double x) {
  x = _clamp(x);
  return x < .5 ? 4 * x * x * x : 1 - math.pow(-2 * x + 2, 3) / 2;
}

/// Draws the nearby experience: a cloud of fine particles that forms the
/// app's mark, a light along the top edge where the other phone is, and the
/// exchange, where the mark dissolves into particles that escape through the
/// top edge and the other app's mark falls in and forms.
class NearbyPainter extends CustomPainter {
  NearbyPainter({
    required this.visuals,
    required this.brand,
    required this.own,
    required this.peer,
    required Listenable repaint,
  }) : super(repaint: repaint);

  final NearbyVisuals Function() visuals;
  final NearbyBrand brand;
  final NearbyCloud? own;
  final NearbyCloud? peer;

  @override
  void paint(Canvas canvas, Size size) {
    final v = visuals();
    final w = size.width;
    final h = size.height;
    final t = v.time;
    final unit = math.min(w, h);
    final k = unit / 200;
    final center = Offset(w / 2, h * (.36 - .1 * v.lift));

    canvas.drawRect(Offset.zero & size, Paint()..color = brand.background);
    canvas.drawRect(
      Offset.zero & size,
      Paint()
        ..shader = ui.Gradient.radial(center, math.max(w, h) * .6, [
          brand.glow.withValues(alpha: .5 + .08 * math.sin(t * 1.3)),
          brand.glow.withValues(alpha: 0),
        ]),
    );

    final formAt = v.formAt;
    final touchAt = v.touchAt;
    final outAt = v.outAt;
    final inAt = v.inAt;
    var scale = 1.0;
    if (touchAt != null && !v.reduceMotion) {
      final d = t - touchAt;
      scale = 1 -
          .07 * math.sin(_clamp(d / .18) * math.pi) +
          .05 * math.sin(_clamp((d - .18) / .35) * math.pi);
    }
    final markHeight = unit * .3 * (1 - .22 * v.lift) * scale;

    // While waiting for the touch, the formed mark hops towards the top edge
    // to show where to touch: crouch, leap, fall, land. It stays anchored at
    // its base, so the squash looks grounded.
    var hop = (dy: 0.0, sx: 1.0, sy: 1.0);
    if (formAt != null && touchAt == null && outAt == null && !v.reduceMotion) {
      final since = t - formAt - NearbyMotion.formed;
      if (since > 0) hop = nearbyHop(since % NearbyMotion.hopPeriod / NearbyMotion.hopPeriod);
    }

    Rect rectFor(NearbyCloud cloud) {
      final height = markHeight * hop.sy;
      final width = markHeight * cloud.art!.aspect * hop.sx;
      final base = center.dy + markHeight / 2 + hop.dy * markHeight;
      return Rect.fromLTWH(center.dx - width / 2, base - height, width, height);
    }

    void drawMark(NearbyCloud? cloud, double alpha, {double? cutTop}) {
      final art = cloud?.art;
      if (art == null || alpha <= 0) return;
      final paint = Paint()
        ..filterQuality = FilterQuality.high
        ..color = Color.fromRGBO(255, 255, 255, _clamp(alpha));
      if (v.failure > 0) paint.colorFilter = ColorFilter.matrix(_saturation(1 - .85 * v.failure));
      canvas.save();
      if (cutTop != null) canvas.clipRect(Rect.fromLTRB(0, cutTop, w, h));
      canvas.drawImageRect(
        art.image,
        Rect.fromLTWH(0, 0, art.image.width.toDouble(), art.image.height.toDouble()),
        rectFor(cloud!),
        paint,
      );
      canvas.restore();
    }

    // The mark: forming, shown, dissolving, then the other app's mark.
    final outD = outAt == null ? null : t - outAt;
    final inD = inAt == null ? null : t - inAt;
    if (inD != null) {
      drawMark(
        peer,
        v.reduceMotion
            ? _smooth(inD / .4)
            : _smooth((inD - NearbyMotion.fall - NearbyMotion.fallSpread * .6) / .5),
      );
    } else if (outD != null) {
      final cloud = own;
      if (v.failure > 0) {
        drawMark(cloud, v.failure);
      } else if (v.reduceMotion) {
        drawMark(cloud, 1 - _smooth(outD / .4));
      } else if (cloud?.art != null) {
        final rect = rectFor(cloud!);
        final cut = rect.top -
            1 +
            (rect.height + 2) * _clamp((outD - NearbyMotion.dissolveAt) / NearbyMotion.dissolve);
        drawMark(cloud, 1, cutTop: cut);
      }
    } else if (formAt != null) {
      final d = t - formAt;
      drawMark(
        own,
        v.reduceMotion
            ? _smooth(d / .4)
            : _smooth(
                (d - NearbyMotion.formDelay - NearbyMotion.flight) / NearbyMotion.formSpread * 1.1,
              ),
      );
    } else if (v.failure > 0) {
      drawMark(own, v.failure);
    }

    if (!v.reduceMotion) {
      final cloud = own;
      if (cloud != null && cloud.art != null) {
        if (formAt == null || t - formAt < NearbyMotion.formed + .4) {
          _cloud(canvas, cloud, rectFor(cloud), center, t, k, formAt);
        }
        if (outD != null && v.failure == 0 && outD < NearbyMotion.outTotal + .3) {
          _leave(canvas, cloud, rectFor(cloud), outD, k);
        }
      } else if (formAt == null) {
        _placeholder(canvas, center, unit, t);
      }
      final arriving = peer;
      if (inD != null && arriving != null && arriving.art != null) {
        _arrive(canvas, arriving, rectFor(arriving), inD, k);
      }
    }

    if (touchAt != null && t - touchAt < 1.1) {
      final d = t - touchAt;
      final y = h * .6 * _easeOut(d / .8);
      final a = .2 * (1 - _clamp(d / 1));
      canvas.drawRect(
        Rect.fromLTRB(0, y - 160 * k, w, y),
        Paint()
          ..shader = ui.Gradient.linear(Offset(0, y - 160 * k), Offset(0, y), [
            const Color(0x00FFC896),
            Color.fromRGBO(255, 214, 170, a),
            const Color(0x00FFD6AA),
          ], const [
            0,
            .8,
            1,
          ]),
      );
    }
  }

  /// The cloud on a sphere, and its particles flying into the mark.
  void _cloud(
    Canvas canvas,
    NearbyCloud c,
    Rect mark,
    Offset center,
    double t,
    double k,
    double? formAt,
  ) {
    final art = c.art!;
    final ang = t * .32;
    final ca = math.cos(ang);
    final sa = math.sin(ang);
    final ct = math.cos(.32);
    final st = math.sin(.32);
    final radius = 76 * k * (1 + .03 * math.sin(t * 1.7));
    c._begin();
    for (var i = 0; i < NearbyArt.particles; i++) {
      final n1 = c._noise[i * 3];
      final n2 = c._noise[i * 3 + 1];
      final sp = c._noise[i * 3 + 2];
      final rr = c._sphere[i * 4 + 3];
      final x0 = c._sphere[i * 4] * rr + .045 * math.sin(t * sp + n1);
      final y0 = c._sphere[i * 4 + 1] * rr + .045 * math.cos(t * sp * .8 + n2);
      final z0 = c._sphere[i * 4 + 2] * rr;
      final x1 = x0 * ca + z0 * sa;
      final z1 = -x0 * sa + z0 * ca;
      final y2 = y0 * ct - z1 * st;
      final z2 = y0 * st + z1 * ct;
      final depth = (z2 + 1) / 2;
      var x = center.dx + x1 * radius;
      var y = center.dy + y2 * radius;
      var alpha = .16 + .62 * depth;
      final size = (.55 + .6 * depth) * k;
      var color = c._tint[i];
      if (formAt != null) {
        final local = t - formAt - NearbyMotion.formDelay - c._delay[i * 2];
        final e = _easeInOut(local / NearbyMotion.flight);
        if (e > 0) {
          final tx = mark.left + art.points[i * 2] * mark.width;
          final ty = mark.top + art.points[i * 2 + 1] * mark.height;
          x += (tx - x) * e;
          y += (ty - y) * e - math.sin(e * math.pi) * 10 * k;
          if (e > .5) color = art.colors[i];
          alpha *= 1 - _smooth((local - NearbyMotion.flight) / .35);
        }
      }
      c._add(x, y, size, color, alpha);
    }
    c._flush(canvas, BlendMode.plus);
  }

  /// This app's mark coming apart from the top down, its particles rising
  /// out through the top edge.
  void _leave(Canvas canvas, NearbyCloud c, Rect mark, double d, double k) {
    final art = c.art!;
    c._begin();
    for (var i = 0; i < NearbyArt.particles; i++) {
      final v = art.points[i * 2 + 1];
      final tau = d - (NearbyMotion.dissolveAt + NearbyMotion.dissolve * v);
      if (tau <= 0) continue;
      final y = mark.top + v * mark.height - (70 * tau + 300 * tau * tau) * k;
      if (y < -4) continue;
      final n1 = c._noise[i * 3];
      final n2 = c._noise[i * 3 + 1];
      final x = mark.left +
          art.points[i * 2] * mark.width +
          math.sin(n1) * 24 * tau * k +
          math.sin(tau * 7 + n2) * 3 * k * math.min(1, tau * 3);
      c._add(x, y, 1.2 * k, art.colors[i], .85);
    }
    c._flush(canvas, BlendMode.srcOver);
  }

  /// The other app's particles falling in from the top and forming its mark.
  void _arrive(Canvas canvas, NearbyCloud c, Rect mark, double d, double k) {
    final art = c.art!;
    c._begin();
    for (var i = 0; i < NearbyArt.particles; i++) {
      final local = d - c._delay[i * 2 + 1];
      final e = local / NearbyMotion.fall;
      if (e <= 0) continue;
      final alpha = .85 * (1 - _smooth((local - NearbyMotion.fall) / .3));
      if (alpha <= 0) continue;
      final n1 = c._noise[i * 3];
      final tx = mark.left + art.points[i * 2] * mark.width;
      final ty = mark.top + art.points[i * 2 + 1] * mark.height;
      final x0 = tx + math.sin(n1) * 23 * k;
      final y0 = -8 * k - n1 / (math.pi * 2) * 80 * k;
      c._add(
        x0 + (tx - x0) * _easeOut(e),
        y0 + (ty - y0) * _easeInOut(e),
        1.2 * k,
        art.colors[i],
        alpha,
      );
    }
    c._flush(canvas, BlendMode.srcOver);
  }

  /// Shown only until the mark is loaded.
  void _placeholder(Canvas canvas, Offset center, double unit, double t) {
    final r = unit * .2 * (1 + .03 * math.sin(t * 1.7));
    canvas.drawCircle(
      center,
      r,
      Paint()
        ..shader = ui.Gradient.radial(center, r, [
          brand.palette.first.withValues(alpha: .35),
          brand.palette.last.withValues(alpha: 0),
        ]),
    );
  }

  static List<double> _saturation(double s) {
    const r = .2126;
    const g = .7152;
    const b = .0722;
    return [
      r * (1 - s) + s, g * (1 - s), b * (1 - s), 0, 0, //
      r * (1 - s), g * (1 - s) + s, b * (1 - s), 0, 0, //
      r * (1 - s), g * (1 - s), b * (1 - s) + s, 0, 0, //
      0, 0, 0, 1, 0,
    ];
  }

  @override
  bool shouldRepaint(NearbyPainter oldDelegate) =>
      oldDelegate.own != own || oldDelegate.peer != peer || oldDelegate.brand != brand;
}

/// The light along the top of the screen, where the other phone is, built
/// the way the system edge glow is: the display outline as a continuous-corner
/// rounded rectangle (a superellipse), stroked on its inside by an angular
/// gradient of the brand colors that turns slowly around the screen centre,
/// in four Gaussian-blurred passes: a wide translucent wash, a bloom, a core
/// and a bright hairline. The widths breathe and swell with the haptic
/// heartbeat. The widget tree fades it out down the sides with a
/// [ShaderMask], so only the top of the outline lights up.
class NearbyEdgePainter extends CustomPainter {
  NearbyEdgePainter({
    required this.visuals,
    required this.brand,
    required this.cornerRadius,
    required this.screenSize,
    required Listenable repaint,
  }) : super(repaint: repaint);

  final NearbyVisuals Function() visuals;
  final NearbyBrand brand;

  /// Corner radius of the display and its full size: the gradient turns
  /// around the centre of the screen, not of the lit band.
  final double cornerRadius;
  final Size screenSize;

  /// Wash, bloom, core and hairline: line width, blur sigma, opacity and how
  /// much the colors are lightened towards white.
  static const _repeats = 5;
  static const _passes = [
    (30.0, 12.0, .45, 0.0),
    (14.0, 7.0, .6, 0.0),
    (4.0, 1.5, .9, .1),
    (1.4, 0.0, .85, .55),
  ];

  @override
  void paint(Canvas canvas, Size size) {
    final v = visuals();
    final presence = v.edge;
    if (presence <= 0) return;
    final t = v.time;
    final palette = brand.palette;
    canvas.clipRect(Offset.zero & size);

    final screen = Offset.zero & screenSize;
    // The top edge spans only about 50 degrees seen from the centre, so the
    // palette repeats round the outline to keep all three colors on it.
    final turn = GradientRotation((t * 16 % 360) * math.pi / 180);
    final breathe = .5 + .5 * math.sin(t * 1.6);
    final swell = 1 + .3 * v.beat;
    for (final (width, sigma, opacity, lighten) in _passes) {
      final lineWidth = (width + (width > 10 ? 3 * breathe : 0)) * swell;
      final inset = lineWidth / 2;
      final colors = [
        for (var j = 0; j <= palette.length * _repeats; j++)
          Color.lerp(palette[j % palette.length], const Color(0xFFFFFFFF), lighten)!
              .withValues(alpha: opacity * presence),
      ];
      final paint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = lineWidth
        ..isAntiAlias = true
        ..shader = SweepGradient(colors: colors, transform: turn).createShader(screen);
      if (sigma > 0) paint.maskFilter = MaskFilter.blur(BlurStyle.normal, sigma * swell);
      canvas.drawRSuperellipse(
        RSuperellipse.fromRectAndRadius(
          screen.deflate(inset),
          Radius.circular(math.max(0, cornerRadius - inset)),
        ),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(NearbyEdgePainter oldDelegate) =>
      oldDelegate.brand != brand ||
      oldDelegate.cornerRadius != cornerRadius ||
      oldDelegate.screenSize != screenSize;
}
