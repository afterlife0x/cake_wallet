#!/usr/bin/env python3
"""Run the contract suite in a real browser, as JavaScript and as WebAssembly.

    python3 tool/audit/browser.py google-chrome
    python3 tool/audit/browser.py firefox

Uses a new profile in a temporary folder and a server that only this computer can
reach. Dart needs a recent stable release for WebAssembly.
"""
import http.server
from pathlib import Path
import subprocess
import sys
import tempfile
import threading

ROOT = Path(__file__).resolve().parents[2]
MARKER = 'PASS threshold recovery contracts'
# Sends what the suite prints, and any error, back to this program.
PAGE = '''<!doctype html><meta charset="utf-8"><title>Contracts</title><script>
const send = (text) => {
  const request = new XMLHttpRequest();
  request.open('POST', '/', false);
  request.send(text);
};
console.log = (...parts) => send(parts.join(' '));
onerror = (message) => send('ERROR ' + message);
onunhandledrejection = (event) => send('ERROR ' + (event.reason?.stack ?? event.reason));
</script>'''
LOADERS = {
    'js': '<script src="suite.js"></script>',
    'wasm': '''<script type="module">
import {compileStreaming} from './suite.mjs';
const app = await compileStreaming(fetch('suite.wasm'));
(await app.instantiate({})).invokeMain();
</script>''',
}


def check(browser, kind, folder):
    site = folder / kind
    site.mkdir()
    subprocess.run(['dart', 'compile', kind, '-O2', 'test/sdk_test.dart', '-o', site / f'suite.{kind}'],
                   cwd=ROOT, check=True, stdout=subprocess.DEVNULL)
    (site / 'index.html').write_text(PAGE + LOADERS[kind])
    lines = []
    finished = threading.Event()

    class Handler(http.server.SimpleHTTPRequestHandler):
        def __init__(self, *args):
            super().__init__(*args, directory=site)

        def do_POST(self):
            line = self.rfile.read(int(self.headers['Content-Length'])).decode()
            self.send_response(204)
            self.end_headers()
            if not lines:
                print(kind, 'in', self.headers['User-Agent'])
            lines.append(line)
            print(' ', line, flush=True)
            if line == MARKER or line.startswith('ERROR'):
                finished.set()

        def log_message(self, *args):
            pass

    server = http.server.ThreadingHTTPServer(('127.0.0.1', 0), Handler)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    profile = folder / f'profile-{kind}'
    profile.mkdir()
    options = (['--headless', '--no-remote', '--profile', profile]
               if 'firefox' in browser.lower() else
               ['--headless=new', '--no-first-run', '--disable-gpu', f'--user-data-dir={profile}'])
    process = subprocess.Popen([browser, *options, f'http://127.0.0.1:{server.server_port}/'],
                               stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    finished.wait(180)
    process.terminate()
    process.wait()
    server.shutdown()
    if MARKER not in lines:
        raise SystemExit(f'The suite did not pass as {kind}')


def main():
    if len(sys.argv) != 2:
        raise SystemExit(__doc__)
    # The browser may still be writing its profile while this folder is removed.
    with tempfile.TemporaryDirectory(ignore_cleanup_errors=True) as folder:
        for kind in LOADERS:
            check(sys.argv[1], kind, Path(folder))
    print('PASS in a real browser, as JavaScript and as WebAssembly')


if __name__ == '__main__':
    main()
