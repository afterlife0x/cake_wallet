#!/usr/bin/env sh
set -eu
cd "$(dirname "$0")/.."
python3 test/no_network.py
dart test/corruption_test.dart
dart test/recovery_test.dart
