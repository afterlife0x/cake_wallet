import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:cake_recovery_engine/cake_recovery_engine.dart';
import 'package:flutter/painting.dart';
import 'package:qr_flutter/qr_flutter.dart';

/// Renders a Guardian share payload (raw CakeShare or encrypted envelope) as a
/// PNG QR code.
///
/// The QR carries the payload as padded Base64url so that scanners on every
/// platform return portable text. The text is written straight into a byte
/// buffer and wiped afterwards, so the payload never becomes a Dart [String].
abstract final class GuardianShareQr {
  static const _alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_';
  static const _quietZoneModules = 4;

  static Future<Uint8List> png(Uint8List payload, {int scale = 6}) async {
    RangeError.checkValueInInterval(scale, 1, 32, 'scale');
    final ascii = _base64Url(payload);
    ui.Image? image;
    try {
      final qr = QrCode.fromUint8List(data: ascii, errorCorrectLevel: QrErrorCorrectLevel.Q);
      final modules = qr.moduleCount;
      final side = (modules + 2 * _quietZoneModules) * scale;
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      canvas.drawRect(Rect.fromLTWH(0, 0, side.toDouble(), side.toDouble()),
          Paint()..color = const Color(0xFFFFFFFF));
      canvas.translate(_quietZoneModules * scale.toDouble(), _quietZoneModules * scale.toDouble());
      QrPainter.withQr(qr: qr, gapless: true, emptyColor: const Color(0xFFFFFFFF))
          .paint(canvas, Size.square(modules * scale.toDouble()));
      image = await recorder.endRecording().toImage(side, side);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      if (data == null) throw StateError('Could not render the guardian QR code.');
      return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
    } finally {
      image?.dispose();
      zeroize(ascii);
    }
  }

  static Uint8List _base64Url(Uint8List binary) {
    final ascii = Uint8List(4 * ((binary.length + 2) ~/ 3));
    var dst = 0;
    for (var src = 0; src < binary.length; src += 3) {
      final hasB = src + 1 < binary.length, hasC = src + 2 < binary.length;
      final a = binary[src], b = hasB ? binary[src + 1] : 0, c = hasC ? binary[src + 2] : 0;
      ascii[dst++] = _alphabet.codeUnitAt(a >> 2);
      ascii[dst++] = _alphabet.codeUnitAt(((a & 3) << 4) | (b >> 4));
      ascii[dst++] = hasB ? _alphabet.codeUnitAt(((b & 15) << 2) | (c >> 6)) : 0x3d;
      ascii[dst++] = hasC ? _alphabet.codeUnitAt(c & 63) : 0x3d;
    }
    return ascii;
  }
}
