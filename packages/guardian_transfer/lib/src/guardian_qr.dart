import "dart:typed_data";
import "dart:ui" as ui;

import "package:qr/qr.dart";

/// The Guardian message QR as a PNG, drawn in Dart for Android. iOS keeps its native
/// CIQRCodeGenerator ("qr" in GuardianTransferPlugin.swift); this mirrors its settings:
/// error correction M, a quiet zone of 4 modules and 8 pixels per module, black on white.
/// Returns null when the text does not fit in a QR code.
Future<Uint8List?> renderGuardianQr(String text) async {
  final QrImage image;
  try {
    image = QrImage(QrCode.fromData(data: text, errorCorrectLevel: QrErrorCorrectLevel.M));
  } on InputTooLongException {
    return null;
  }
  const quiet = 4;
  const scale = 8;
  final modules = image.moduleCount;
  final size = (modules + 2 * quiet) * scale;
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  canvas.drawRect(
    ui.Rect.fromLTWH(0, 0, size.toDouble(), size.toDouble()),
    ui.Paint()..color = const ui.Color(0xFFFFFFFF),
  );
  final dark = ui.Paint()
    ..color = const ui.Color(0xFF000000)
    ..isAntiAlias = false;
  for (var row = 0; row < modules; row++) {
    for (var column = 0; column < modules; column++) {
      if (!image.isDark(row, column)) {
        continue;
      }
      canvas.drawRect(
        ui.Rect.fromLTWH(
          ((column + quiet) * scale).toDouble(),
          ((row + quiet) * scale).toDouble(),
          scale.toDouble(),
          scale.toDouble(),
        ),
        dark,
      );
    }
  }
  final picture = recorder.endRecording();
  final rendered = await picture.toImage(size, size);
  try {
    final png = await rendered.toByteData(format: ui.ImageByteFormat.png);
    return png?.buffer.asUint8List();
  } finally {
    rendered.dispose();
    picture.dispose();
  }
}
