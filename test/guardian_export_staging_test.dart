import 'dart:io';

import 'package:cake_wallet/core/guardian_recovery/guardian_export_staging.dart';
import 'package:flutter_test/flutter_test.dart';

/// An exported share waits in a private temporary folder for the share sheet.
/// A process killed meanwhile never runs the export's own cleanup, so startup
/// and the duress wipe remove the whole staging root.
void main() {
  tearDown(GuardianExportStaging.purge);

  test('exports stage under one root that purge removes entirely', () async {
    final first = await GuardianExportStaging.create();
    final second = await GuardianExportStaging.create();
    expect(first.path, isNot(second.path));
    expect(first.parent.path, GuardianExportStaging.root.path);
    // A share left behind by a killed process.
    await File('${first.path}/guardian-1.cake').writeAsBytes([1, 2, 3]);

    await GuardianExportStaging.purge();

    expect(await GuardianExportStaging.root.exists(), isFalse);
    await GuardianExportStaging.purge(); // Nothing left: still no error.
  });
}
