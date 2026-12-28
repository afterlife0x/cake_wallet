#!/usr/bin/env python3
"""Run the contract suite, the isolate test and the memory search on a phone.

    flutter devices                                 # Also lists emulators
    python3 tool/audit/phone.py DEVICE --release

Needs Flutter. Builds a small app from the tests in a temporary folder, installs it
and shows what it prints. A simulator for iOS only runs without --release. The app is
called tr_probe: delete it from the phone afterwards.
"""
import argparse
from pathlib import Path
import shutil
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[2]
EXPECTED = {'PASS threshold recovery contracts',
            'PASS results outlive the isolate that made them',
            'PASS no secret or share survives in memory'}
PUBSPEC = '''name: tr_probe
publish_to: none
environment:
  sdk: '>=3.5.0 <4.0.0'
dependencies:
  flutter:
    sdk: flutter
  crypto: ^3.0.2
  threshold_recovery:
    path: %s
'''
MAIN = '''import 'dart:async';
import 'dart:ffi';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'test/isolate_test.dart' as isolates;
import 'test/memory_test.dart' as memory;
import 'test/sdk_test.dart' as suite;

void note(Object line) => Zone.root.print('TR| $line');

Future<void> main() async {
  runApp(const SizedBox());
  note('${Abi.current()}, ${kReleaseMode ? 'release' : 'debug'}, '
      '${Platform.operatingSystemVersion}');
  for (final run in [suite.main, isolates.main, memory.main]) {
    try {
      await runZoned(run,
          zoneSpecification:
              ZoneSpecification(print: (_, __, ___, line) => note(line)));
    } catch (error, stack) {
      note('ERROR $error');
      '$stack'.split('\\n').take(8).forEach(note);
    }
  }
  note('END');
}
'''


def main():
    parser = argparse.ArgumentParser(description=__doc__,
                                     formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('device', help='An ID from "flutter devices"')
    parser.add_argument('--release', action='store_true', help='Compiled as in an app store')
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(ignore_cleanup_errors=True) as folder:
        app = Path(folder) / 'tr_probe'
        subprocess.run(['flutter', 'create', '--no-pub', '--empty', '--platforms=ios,android',
                        '--org=audit.local', app], check=True, stdout=subprocess.DEVNULL)
        for name in ('test', 'example'):
            shutil.copytree(ROOT / name, app / 'lib' / name)
        (app / 'pubspec.yaml').write_text(PUBSPEC % ROOT)
        (app / 'lib/main.dart').write_text(MAIN)
        mode = ['--release'] if args.release else ['--debug']
        process = subprocess.Popen(['flutter', 'run', *mode, '-d', args.device], cwd=app, text=True,
                                   stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                   stderr=subprocess.STDOUT)
        seen = []
        for line in process.stdout:
            _, marker, text = line.rstrip().partition('TR| ')
            print(text if marker else f'  {line.rstrip()}', flush=True)
            if marker:
                seen.append(text)
            if text == 'END':
                break
        process.terminate()
        process.communicate()
    if EXPECTED - set(seen):
        raise SystemExit('Did not pass: ' + ', '.join(sorted(EXPECTED - set(seen))))
    print('PASS on this device')


if __name__ == '__main__':
    main()
