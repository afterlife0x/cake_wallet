#!/usr/bin/env python3
"""Break lib/ in one small way at a time and list the faults no test notices.

Works on temporary copies and never changes this checkout. Each fault runs the
contract suite first. Survivors also run the native memory test, or the
JavaScript build when the fault is in the browser backend.

accepted.txt explains the faults that change nothing. Each line there covers one
survivor. Any other makes this program fail: add a test for it, or an explanation
if none is possible.
"""
import argparse
import collections
import concurrent.futures
import os
from pathlib import Path
import re
import shutil
import signal
import subprocess
import sys
import tempfile
import threading
import time

ROOT = Path(__file__).resolve().parents[2]
ACCEPTED = Path(__file__).with_name('accepted.txt')
NEEDED = ('lib', 'test', 'example', 'pubspec.yaml', 'pubspec.lock')
SWAPS = [('==', '!='), ('!=', '=='), ('<=', '<'), ('>=', '>'), (' < ', ' <= '),
         (' > ', ' >= '), ('&&', '||'), ('||', '&&'), (' ^ ', ' | '),
         (' ^= ', ' |= '), (' + ', ' - '), (' - ', ' + '), (' << ', ' >> '),
         (' >>> ', ' << '), (' & ', ' | '), ('true', 'false'), ('false', 'true')]
SKIPPED = ('import', 'export', 'library', 'part ', '@', 'typedef')
TRACK = '-Dthreshold_recovery.track_buffers=true'
SHIM = ('globalThis.self=globalThis;globalThis.window={isSecureContext:true,'
        'crypto:globalThis.crypto};require(process.argv[1])')


def blank_text(line):
    """Hide comments and string contents. Wording is not behavior."""
    line = re.sub(r'//.*', lambda m: ' ' * len(m[0]), line)
    return re.sub(r'"[^"]*"|\'[^\']*\'',
                  lambda m: m[0][0] + '_' * (len(m[0]) - 2) + m[0][0], line)


def faults(path):
    for number, line in enumerate(path.read_text().split('\n')):
        code = blank_text(line)
        text = code.strip()
        if not text or text.startswith(SKIPPED):
            continue
        for old, new in SWAPS:
            pattern = rf'\b{old}\b' if old.isalpha() else re.escape(old)
            for m in re.finditer(pattern, code):
                around = code[max(0, m.start() - 1):m.end() + 1]
                if old in ('==', '<=', '>=') and re.search('=>|<<=|>>=', around):
                    continue
                yield number, line[:m.start()] + new + line[m.end():], f'{old.strip()} becomes {new.strip()}'
        for m in re.finditer(r'(?<![\w.\[])\d+(?!\w)', code):
            yield number, line[:m.start()] + str(int(m[0]) + 1) + line[m.end():], f'{m[0]} becomes {int(m[0]) + 1}'
        if re.fullmatch(r'(memory\.)?\w[\w.?]*\([^{]*\);', text) and not text.startswith(('return', 'super')):
            yield number, '', 'call removed'
        if re.fullmatch(r'\w[\w.\[\]]* [|^]?= .*;', text):
            yield number, '', 'assignment removed'
        if re.fullmatch(r'throw .*;', text):
            yield number, ';', 'throw removed'
        if re.fullmatch(r'if \(.*\) (throw|return|continue).*;', text):
            yield number, '', 'check removed'


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--jobs', type=int, default=max(1, (os.cpu_count() or 2) - 1))
    parser.add_argument('files', nargs='*', help='Only files whose path contains one of these')
    args = parser.parse_args()
    todo = [(path.relative_to(ROOT), *fault)
            for path in sorted((ROOT / 'lib').rglob('*.dart'))
            if not args.files or any(f in str(path) for f in args.files)
            for fault in faults(path)]
    local = threading.local()
    endless = []

    with tempfile.TemporaryDirectory(prefix='mutate-') as folder:
        def workspace():
            if not hasattr(local, 'path'):
                local.path = Path(folder) / str(threading.get_ident())
                local.path.mkdir()
                for name in NEEDED:
                    copy = shutil.copytree if (ROOT / name).is_dir() else shutil.copy
                    copy(ROOT / name, local.path / name)
                subprocess.run(['dart', 'pub', 'get', '--offline'], cwd=local.path,
                               check=True, capture_output=True)
            return local.path

        def passes(command, marker, cwd):
            process = subprocess.Popen(command, cwd=cwd, text=True, start_new_session=True,
                                       stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
            try:
                output, _ = process.communicate(timeout=limit)
            except subprocess.TimeoutExpired:
                # The dart command runs in a child, which would go on forever.
                os.killpg(process.pid, signal.SIGKILL)
                process.communicate()
                endless.append(cwd)
                return False
            if process.returncode == 254:
                return None  # Does not compile.
            return process.returncode == 0 and marker in output

        def attempt(fault):
            relative, number, replacement, what = fault
            cwd = workspace()
            target = cwd / relative
            original = (ROOT / relative).read_text()
            lines = original.split('\n')
            before, lines[number] = lines[number].strip(), replacement
            target.write_text('\n'.join(lines))
            suite = 'PASS threshold recovery contracts'
            try:
                outcome = passes(['dart', TRACK, 'test/sdk_test.dart'], suite, cwd)
                if outcome and relative.name == 'memory_browser.dart':
                    subprocess.run(['dart', 'compile', 'js', TRACK, 'test/sdk_test.dart', '-o', 'suite.js'],
                                   cwd=cwd, capture_output=True, check=True)
                    outcome = passes(['node', '-e', SHIM, str(cwd / 'suite.js')], suite, cwd)
                elif outcome and sys.platform in ('darwin', 'linux'):
                    subprocess.run(['dart', 'compile', 'exe', 'test/memory_test.dart', '-o', 'memory.exe'],
                                   cwd=cwd, capture_output=True, check=True)
                    outcome = passes([str(cwd / 'memory.exe')], 'PASS no secret', cwd)
            finally:
                target.write_text(original)
            return outcome, (relative.as_posix(), what, before), number + 1

        # Tests that fail anyway, or have too little time, would seem to notice
        # every fault.
        limit = 300
        for name in ('lib/src/gf256.dart', 'lib/src/memory_browser.dart'):
            first = (ROOT / name).read_text().split('\n')[0]
            start = time.monotonic()
            if not attempt((Path(name), 0, first, 'unchanged'))[0]:
                raise SystemExit('The tests fail without any fault. Run tool/verify.py')
            limit = min(limit, max(10, 4 * (time.monotonic() - start)))
        with concurrent.futures.ThreadPoolExecutor(args.jobs) as pool:
            results = list(pool.map(attempt, todo))
    accepted = collections.Counter(
        tuple(line.split(' | ')[:3]) for line in ACCEPTED.read_text().split('\n')
        if line and not line.startswith('#'))
    missed = [(fault, number) for outcome, fault, number in results if outcome]
    unexplained = []
    for fault, number in missed:
        if accepted[fault] > 0:
            accepted[fault] -= 1
        else:
            unexplained.append((fault, number))
    invalid = sum(outcome is None for outcome, _, _ in results)
    print(f'{len(results)} faults: {len(results) - len(missed) - invalid} detected '
          f'({len(endless)} by never finishing), '
          f'{len(missed) - len(unexplained)} accepted, {len(unexplained)} unexplained, '
          f'{invalid} do not compile')
    for (file, what, before), number in unexplained:
        print(f'{file} | {what} | {before} | line {number}')
    if not args.files:
        for fault in accepted.elements():
            print('No longer needed in accepted.txt:', ' | '.join(fault))
    if unexplained:
        raise SystemExit(1)


if __name__ == '__main__':
    main()
