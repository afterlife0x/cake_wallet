import 'dart:io';

import 'package:cake_wallet/core/guardian_recovery/guardian_archive.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory root;
  late Directory typeDir;
  final archiveBytes = List<int>.generate(64, (i) => i);

  Future<Directory> wallet(String name) async {
    final dir = await Directory('${typeDir.path}/$name').create(recursive: true);
    await File('${dir.path}/$name.keys').writeAsString('keys');
    return dir;
  }

  Future<List<Directory>> stages() async => typeDir
      .list()
      .where((e) => e is Directory && e.path.contains('.guardians-rename-'))
      .cast<Directory>()
      .toList();

  setUp(() async {
    root = await Directory.systemTemp.createTemp('guardian-rename-test-');
    typeDir = await Directory('${root.path}/monero').create(recursive: true);
    // Loose files beside the wallet type directories must not break the scan.
    await File('${root.path}/stray.txt').writeAsString('x');
  });

  tearDown(() => root.delete(recursive: true));

  test('detach and attach move the archive and remove the stage', () async {
    final old = await wallet('old');
    await File('${old.path}/${GuardianArchive.fileName}').writeAsBytes(archiveBytes);
    final staged = (await GuardianArchive.detach(old.path, renamedTo: 'new'))!;
    expect(await File('${old.path}/${GuardianArchive.fileName}').exists(), isFalse);
    final renamed = await wallet('new');
    await GuardianArchive.attach(staged, renamed.path);
    expect(await File('${renamed.path}/${GuardianArchive.fileName}').readAsBytes(), archiveBytes);
    expect(await stages(), isEmpty);
  });

  test('crash after the rename finished puts the archive in the new wallet', () async {
    final old = await wallet('old');
    await File('${old.path}/${GuardianArchive.fileName}').writeAsBytes(archiveBytes);
    await GuardianArchive.detach(old.path, renamedTo: 'new');
    await old.delete(recursive: true);
    final renamed = await wallet('new');

    await GuardianArchive.reconcileInterrupted(root);

    expect(await File('${renamed.path}/${GuardianArchive.fileName}').readAsBytes(), archiveBytes);
    expect(await stages(), isEmpty);
  });

  test('crash before the rename copied anything returns the archive to the old wallet', () async {
    final old = await wallet('old');
    await File('${old.path}/${GuardianArchive.fileName}').writeAsBytes(archiveBytes);
    await GuardianArchive.detach(old.path, renamedTo: 'new');

    await GuardianArchive.reconcileInterrupted(root);

    expect(await File('${old.path}/${GuardianArchive.fileName}').readAsBytes(), archiveBytes);
    expect(await Directory('${typeDir.path}/new').exists(), isFalse);
    expect(await stages(), isEmpty);
  });

  test('crash while both wallet directories exist gives both the archive', () async {
    final old = await wallet('old');
    await File('${old.path}/${GuardianArchive.fileName}').writeAsBytes(archiveBytes);
    await GuardianArchive.detach(old.path, renamedTo: 'new');
    final renamed = await wallet('new');

    await GuardianArchive.reconcileInterrupted(root);

    expect(await File('${old.path}/${GuardianArchive.fileName}').readAsBytes(), archiveBytes);
    expect(await File('${renamed.path}/${GuardianArchive.fileName}').readAsBytes(), archiveBytes);
    expect(await stages(), isEmpty);
  });

  test('archive stays staged when no wallet directory can take it', () async {
    final old = await wallet('old');
    await File('${old.path}/${GuardianArchive.fileName}').writeAsBytes(archiveBytes);
    final staged = (await GuardianArchive.detach(old.path, renamedTo: 'new'))!;
    await old.delete(recursive: true);

    await GuardianArchive.reconcileInterrupted(root);

    expect(await staged.readAsBytes(), archiveBytes);
  });

  test('a rename interrupted before the data root moved still completes', () async {
    // The iOS app container path changes on updates and restores.
    final old = await wallet('old');
    await File('${old.path}/${GuardianArchive.fileName}').writeAsBytes(archiveBytes);
    await GuardianArchive.detach(old.path, renamedTo: 'new');
    await old.delete(recursive: true);
    await wallet('new');
    final moved = await root.rename('${root.path}-moved');
    root = moved; // tearDown removes the moved tree.

    await GuardianArchive.reconcileInterrupted(moved);

    expect(await File('${moved.path}/monero/new/${GuardianArchive.fileName}').readAsBytes(),
        archiveBytes);
    expect(
        await Directory('${moved.path}/monero')
            .list()
            .where((e) => e.path.contains('.guardians-rename-'))
            .isEmpty,
        isTrue);
  });

  test('a journal from an older build with stale absolute paths is resolved by name', () async {
    final old = await wallet('old');
    await File('${old.path}/${GuardianArchive.fileName}').writeAsBytes(archiveBytes);
    await GuardianArchive.detach(old.path, renamedTo: 'new');
    final stage = (await stages()).single;
    await File('${stage.path}/intent.json').writeAsString(
        '{"from":"/stale/container/wallets/monero/old","to":"/stale/container/wallets/monero/new"}');
    await old.delete(recursive: true);
    final renamed = await wallet('new');

    await GuardianArchive.reconcileInterrupted(root);

    expect(await File('${renamed.path}/${GuardianArchive.fileName}').readAsBytes(), archiveBytes);
    expect(await stages(), isEmpty);
  });

  test('stage left before the archive moved is removed', () async {
    await Directory('${typeDir.path}/.guardians-rename-empty').create();
    await GuardianArchive.reconcileInterrupted(root);
    expect(await stages(), isEmpty);
  });
}
