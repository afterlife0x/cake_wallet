import 'dart:io';

import 'package:cw_core/utils/print_verbose.dart';

/// Where an exported Guardian file waits for the share sheet outside iOS (iOS
/// stages natively in AppDelegate's `cake-guardian-exports`, cleared at launch
/// and on a duress wipe).
///
/// Each export removes its own folder when it ends. A process killed while
/// the share sheet is open never reaches that cleanup, so the whole root is
/// also removed at startup and on a duress wipe.
abstract final class GuardianExportStaging {
  static Directory get root => Directory('${Directory.systemTemp.path}/cake-guardian-exports');

  /// A fresh folder for one export.
  static Future<Directory> create() async {
    await root.create(recursive: true);
    return root.createTemp('export-');
  }

  /// Removes every staged export. Never throws.
  static Future<void> purge() async {
    try {
      if (await root.exists()) await root.delete(recursive: true);
    } catch (error) {
      printV('Guardian export staging: not removed: $error');
    }
  }
}
