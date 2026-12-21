import 'dart:io';
import 'package:flutter/services.dart';

/// Each operation owns its staging directory. Only encrypted deliverables live
/// outside it. Initialize once at app startup, before accepting backup requests.
class BackupWorkspace {
  static const workName = '~_BACKUP_WORK';
  static const exportName = '~_BACKUP_EXPORTS';

  static Future<void> cleanInterrupted(Directory appDir) async {
    final work = Directory('${appDir.path}/$workName');
    if (await work.exists()) await work.delete(recursive: true);
    final legacy = Directory('${appDir.path}/~_BACKUP_TMP');
    if (await legacy.exists()) {
      await for (final entry in legacy.list(followLinks: false)) {
        final name = entry.uri.pathSegments.last;
        if (entry is File && (name.endsWith('.tmp.zip') || name.endsWith('_TMP'))) {
          await entry.delete();
        }
      }
    }
  }

  static Future<T> run<T>(Directory appDir, Future<T> Function(Directory) operation) async {
    final root = await Directory('${appDir.path}/$workName').create(recursive: true);
    final stage = await root.createTemp('operation-');
    try {
      if (Platform.isIOS) {
        await const MethodChannel('com.cake_wallet/guardians')
            .invokeMethod<void>('protectBackupWork', stage.path);
      }
      return await operation(stage);
    } finally {
      await stage.delete(recursive: true);
    }
  }

  static bool excludes(String path) => Uri.file(path)
      .pathSegments
      .any((segment) => segment == workName || segment == exportName || segment == '~_BACKUP_TMP');
}
