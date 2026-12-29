// Reads this process's own memory after everything was wiped and looks for what
// should be gone. Runs on macOS and Linux as a native executable, and on phones
// with tool/audit/phone.py.
import 'dart:collection';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:threshold_recovery/engine.dart';
import 'package:threshold_recovery/src/gf256.dart';
import 'package:threshold_recovery/src/hedged_random.dart';
import 'package:threshold_recovery/src/sha256.dart';
import 'package:threshold_recovery/threshold_recovery.dart';

final _process = DynamicLibrary.process();
final _malloc = _process.lookupFunction<Pointer<Uint8> Function(Size),
    Pointer<Uint8> Function(int)>('malloc');

/// Native memory. The collector never moves it, so any other copy was made by
/// the SDK and not by this test.
Uint8List _native(int length) => _malloc(length).asTypedList(length);

const _mask = 0xa5;
const _length = 12;
const _chunk = 1 << 20;
final _window = _malloc(_chunk + _length);

/// Bytes to look for, stored masked so that the search never finds itself.
Uint8List _pattern(int Function(int) byte) {
  final pattern = _native(_length);
  for (var i = 0; i < _length; i++) {
    pattern[i] = byte(i) ^ _mask;
  }
  return pattern;
}

/// Every form in which a value of 32 bytes or more passes through the code.
List<Uint8List> _traces(Uint8List value, {int from = 0, bool key = false}) => [
      for (final start in [0, 20]) _pattern((i) => value[from + start + i]),
      // SHA-256 loads big-endian words, which reverses every four bytes. Where
      // the first word starts depends on the length of the label.
      for (var start = 0; start < 4; start++)
        _pattern((i) => value[from + start + (i ^ 3)]),
      // HMAC combines its key with two constants.
      if (key)
        for (final pad in [0x36, 0x5c]) ...[
          _pattern((i) => value[from + i] ^ pad),
          _pattern((i) => value[from + (i ^ 3)] ^ pad),
        ],
    ];

/// How often each pattern occurs in the memory of this process.
List<int> _count(List<Uint8List> patterns) {
  final view = _window.asTypedList(_chunk + _length);
  final own = _window.address;
  // Patterns by their first two bytes, for a single lookup per position.
  final starts = List<List<int>?>.filled(1 << 16, null);
  for (final (which, pattern) in patterns.indexed) {
    final start = (pattern[0] ^ _mask) << 8 | (pattern[1] ^ _mask);
    (starts[start] ??= []).add(which);
  }
  final hits = List.filled(patterns.length, 0);
  final apple = Platform.isMacOS || Platform.isIOS;
  (apple ? _macRegions : _linuxRegions)((start, size, load) {
    for (var offset = 0; offset < size; offset += _chunk) {
      final from = start + offset;
      if (from < own + _chunk + _length && own < from + _chunk + _length) {
        continue;
      }
      final available = min(_chunk + _length, size - offset);
      if (!load(from, available)) continue;
      for (var i = 0; i <= available - _length && i < _chunk; i++) {
        final candidates = starts[view[i] << 8 | view[i + 1]];
        if (candidates == null) continue;
        for (final which in candidates) {
          final pattern = patterns[which];
          var k = 2;
          while (k < _length && view[i + k] ^ _mask == pattern[k]) {
            k++;
          }
          if (k == _length) hits[which]++;
        }
      }
    }
  });
  return hits;
}

typedef _Visitor = void Function(
    int start, int size, bool Function(int from, int length) load);

void _macRegions(_Visitor visit) {
  final task = _process.lookup<Uint32>('mach_task_self_').value;
  final region = _process.lookupFunction<
      Int32 Function(Uint32, Pointer<Uint64>, Pointer<Uint64>, Int32,
          Pointer<Int32>, Pointer<Uint32>, Pointer<Uint32>),
      int Function(int, Pointer<Uint64>, Pointer<Uint64>, int, Pointer<Int32>,
          Pointer<Uint32>, Pointer<Uint32>)>('mach_vm_region');
  final read = _process.lookupFunction<
      Int32 Function(Uint32, Uint64, Uint64, Uint64, Pointer<Uint64>),
      int Function(
          int, int, int, int, Pointer<Uint64>)>('mach_vm_read_overwrite');
  final start = _malloc(8).cast<Uint64>()..value = 0;
  final size = _malloc(8).cast<Uint64>();
  final info = _malloc(64).cast<Int32>();
  final count = _malloc(4).cast<Uint32>();
  final object = _malloc(4).cast<Uint32>();
  final done = _malloc(8).cast<Uint64>();
  while (true) {
    count.value = 9; // VM_REGION_BASIC_INFO_64
    if (region(task, start, size, 9, info, count, object) != 0) return;
    if (info[0] & 3 == 3) {
      visit(
          start.value,
          size.value,
          (from, length) =>
              read(task, from, length, _window.address, done) == 0);
    }
    start.value += size.value;
  }
}

void _linuxRegions(_Visitor visit) {
  for (final line in File('/proc/self/maps').readAsLinesSync()) {
    final parts = line.split(RegExp('[ -]+'));
    if (!parts[2].startsWith('rw')) continue;
    final start = int.parse(parts[0], radix: 16);
    visit(start, int.parse(parts[1], radix: 16) - start,
        Platform.isAndroid ? _loadOnAndroid : _loadOnLinux);
  }
}

final _memory = File('/proc/self/mem').openSync();

bool _loadOnLinux(int from, int length) {
  try {
    _memory.setPositionSync(from);
    return _memory.readIntoSync(_window.asTypedList(length)) == length;
  } on FileSystemException {
    return false;
  }
}

/// Released apps may not open /proc/self/mem on Android, not even their own.
final _read = _process.lookupFunction<
    IntPtr Function(Int, Pointer<Size>, UnsignedLong, Pointer<Size>,
        UnsignedLong, UnsignedLong),
    int Function(
        int, Pointer<Size>, int, Pointer<Size>, int, int)>('process_vm_readv');
final _spans = _malloc(4 * sizeOf<Size>()).cast<Size>();

bool _loadOnAndroid(int from, int length) {
  // Two pairs of an address and a length: where to and where from.
  _spans[0] = _window.address;
  _spans[1] = _spans[3] = length;
  _spans[2] = from;
  return _read(pid, _spans, 1, _spans + 2, 1, 0) == length;
}

Object? _garbage;

/// Makes garbage until the collector has run several times, which copies every
/// managed buffer in use at this moment. It then stays idle until about as much
/// garbage exists again. That is long enough for this test to wipe what the SDK
/// returns, which is ordinary memory.
void _collect() {
  for (var i = 0; i < 3; i++) {
    final canary = WeakReference(Object());
    while (canary.target != null) {
      _garbage = [_garbage == null, i];
    }
  }
}

/// Leaves no copy of its input behind, unlike a digest from package:crypto.
Uint8List _identity(Uint8List key) {
  _collect();
  final result = Uint8List(32);
  for (var i = 0; i < 32; i++) {
    result[i] = key[i] * 167 + key[(i + 1) % 32] * 59 + 13;
  }
  return result;
}

final _random = Random.secure();

Uint8List _key() {
  final key = _native(32);
  for (var i = 0; i < 32; i++) {
    key[i] = _random.nextInt(256);
  }
  return key;
}

/// Splits a new key and moves the files out of reach of the collector.
Future<(List<Uint8List>, Uint8List, List<Uint8List>)> _backup(
    int version) async {
  final key = _key();
  final identity = _identity(key);
  final traces = _traces(key, key: true);
  final files = await ThresholdRecovery.split(
      secret: key, threshold: 3, total: 5, formatVersion: version);
  final size = version == 1 ? 32 : 97;
  final points = _native(3 * size);
  final moved = <Uint8List>[];
  for (final file in files) {
    moved.add(_native(file.length)..setAll(0, file));
    zeroize(file);
  }
  for (final (i, file) in moved.indexed) {
    final start = file.length - 32 - size;
    for (var from = start; from < start + size - 1; from += 32) {
      traces.addAll(_traces(file, from: from));
    }
    if (i < 3) {
      points.setAll(i * size, Uint8List.sublistView(file, start, start + size));
    }
  }
  if (version == 2) {
    // What the polynomials hide, and the random seed inside it.
    final payload = _native(size);
    Interpolation(Uint8List.fromList([1, 2, 3])).evaluate(points, payload);
    final seed = _native(32);
    sha256([Uint8List.sublistView(payload, 32), Uint8List(4)], seed);
    for (var i = 0; i < 32; i++) {
      seed[i] ^= payload[i];
    }
    traces.addAll(_traces(seed));
    for (final from in [0, 32, 64]) {
      traces.addAll(_traces(payload, from: from));
    }
    zeroize(payload);
    zeroize(seed);
  }
  zeroize(points);
  return (moved, identity, traces);
}

void _expectNone(String when, List<Uint8List> traces) {
  final hits = _count(traces).reduce((a, b) => a + b);
  if (hits != 0) throw StateError('$hits secret fragments survive $when');
}

Future<void> _expectMismatch(Future<Object> Function() body) async {
  try {
    await body();
  } on IdentityMismatch {
    return;
  }
  throw StateError('Another identity was accepted');
}

Future<void> _publicApi(int version) async {
  final (files, identity, traces) = await _backup(version);
  for (final file in files.skip(3)) {
    ThresholdRecovery.inspect(file);
    file[file.length - 1] ^= 1;
    try {
      ThresholdRecovery.inspect(file);
      throw StateError('A damaged file was accepted');
    } on CorruptShareException {
      zeroize(file);
    }
  }
  zeroize(await ThresholdRecovery.recover(
      files: files.sublist(0, 3),
      expectedPublicKey: identity,
      derivePublicKey: _identity));
  _expectNone('a split, an inspection and a recovery', traces);

  for (final recover in [
    ThresholdRecovery.recover,
    ThresholdRecovery.recoverRobust,
  ]) {
    final (files, _, traces) = await _backup(version);
    await _expectMismatch(() => recover(
        files: files, expectedPublicKey: identity, derivePublicKey: _identity));
    _expectNone('a rejected recovery', traces);
  }

  final (some, _, someTraces) = await _backup(version);
  some.last[0] = 0;
  try {
    await ThresholdRecovery.recover(
        files: some, expectedPublicKey: identity, derivePublicKey: _identity);
    throw StateError('An unreadable file was accepted');
  } on MalformedShareException {
    _expectNone('a recovery with an unreadable file', someTraces);
  }

  final (good, goodIdentity, goodTraces) = await _backup(version);
  final (other, _, otherTraces) = await _backup(version);
  final robust = await ThresholdRecovery.recoverRobust(
      files: [good[0], other[1], good[2], good[3], good[4]],
      expectedPublicKey: goodIdentity,
      derivePublicKey: _identity);
  zeroize(robust.secret);
  for (final file in [good[1], ...other]) {
    zeroize(file);
  }
  _expectNone('a robust recovery', [...goodTraces, ...otherTraces]);

  final wrong = _key();
  final wrongTraces = _traces(wrong, key: true);
  await _expectMismatch(() => ThresholdRecovery.split(
      secret: wrong,
      threshold: 3,
      total: 5,
      formatVersion: version,
      expectedPublicKey: identity,
      derivePublicKey: _identity));
  _expectNone('a rejected split', wrongTraces);
}

/// Plays back known bytes, which makes the values inside the SDK predictable.
final class _Known implements Random {
  _Known(this._bytes);
  final Uint8List _bytes;
  int _next = 0;

  @override
  int nextInt(int max) => _bytes[_next++ % _bytes.length];

  @override
  bool nextBool() => throw UnsupportedError('Not used');

  @override
  double nextDouble() => throw UnsupportedError('Not used');
}

/// Values that the public API never shows: coefficients and hedging keys.
void _internals() {
  final coefficients = _key();
  final coefficientTraces = _traces(coefficients);
  final random = _Known(coefficients);
  sharePoints(_native(1), 33, 33, () {
    _collect();
    return random.nextInt(256);
  }, _native(33));
  zeroize(coefficients);
  _expectNone('sharing with known coefficients', coefficientTraces);

  final secret = _key();
  final salt = _key();
  final key = _native(32);
  final block = _native(32);
  final domain = utf8.encode('threshold_recovery/hedge/1\n');
  hmacSha256(secret, [domain, salt], key);
  hmacSha256(key, [Uint8List(4)], block);
  final traces = [
    ..._traces(secret, key: true),
    ..._traces(key, key: true),
    ..._traces(block),
  ];
  final expected = salt[0] ^ block[31];
  zeroize(key);
  zeroize(block);
  final hedged = HedgedRandom(secret, Uint8List(0), _Known(salt));
  // The output shows that these are the key and the block in use.
  if (hedged.nextByte() != expected) throw StateError('Unexpected output');
  hedged.dispose();
  zeroize(secret);
  _expectNone('hedged randomness', traces);
}

/// Notes the state of Apple's timing switch whenever the engine reads it.
final class _Watched extends ListBase<RecoveryShare> {
  _Watched(this._shares, this._note);
  final List<RecoveryShare> _shares;
  final void Function() _note;

  @override
  int get length {
    _note();
    return _shares.length;
  }

  @override
  set length(int value) => _shares.length = value;

  @override
  RecoveryShare operator [](int index) => _shares[index];

  @override
  void operator []=(int index, RecoveryShare value) => _shares[index] = value;
}

/// Every operation on a secret has data-independent timing on systems that offer
/// it, and leaves the thread of the host as it was, also after an error.
Future<void> _steadyTiming() async {
  if (!_process.providesSymbol('timingsafe_enable_if_supported')) return;
  final enable = _process.lookupFunction<Uint64 Function(), int Function()>(
      'timingsafe_enable_if_supported');
  final restore =
      _process.lookupFunction<Void Function(Uint64), void Function(int)>(
          'timingsafe_restore_if_supported');
  int state() {
    final before = enable();
    restore(before);
    return before;
  }

  final outside = state();
  final inside = <int>[];
  Uint8List identity(Uint8List key) {
    inside.add(state());
    return Uint8List.fromList(key);
  }

  final key = _key();
  final engine = RecoveryEngine(derivePublicKey: identity);
  Future<List<Uint8List>> split() => ThresholdRecovery.split(
      secret: Uint8List.fromList(key),
      threshold: 2,
      total: 2,
      expectedPublicKey: key,
      derivePublicKey: identity);
  final wrong = Uint8List(32);
  final work = <String, Future<Object> Function()>{
    'split': split,
    'recover': () async => ThresholdRecovery.recover(
        files: await split(),
        expectedPublicKey: key,
        derivePublicKey: identity),
    'recoverRobust': () async => ThresholdRecovery.recoverRobust(
        files: await split(),
        expectedPublicKey: key,
        derivePublicKey: identity),
    'splitSecret': () => engine.splitSecret(
        secret: Uint8List.fromList(key),
        threshold: 2,
        totalShares: 2,
        userLabel: '',
        expectedPublicKey: key),
    'combineShares': () async => engine.combineShares(_Watched(
        [...(await split()).map(RecoveryShare.fromBytes)],
        () => inside.add(state()))),
    'a rejected recovery': () async => _expectMismatch(() async =>
        ThresholdRecovery.recover(
            files: await split(),
            expectedPublicKey: wrong,
            derivePublicKey: identity)).then((_) => 0),
  };
  for (final MapEntry(key: name, value: run) in work.entries) {
    inside.clear();
    await run();
    if (inside.isEmpty || inside.contains(outside) || state() != outside) {
      throw StateError(
          '$name: outside $outside, inside $inside, then ${state()}');
    }
  }
}

Future<void> main() async {
  // First show that the scanner finds every form, in both kinds of memory.
  final control = _key();
  final traces = _traces(control, key: true);
  final copies = [
    for (final trace in traces)
      Uint8List.fromList([for (final byte in trace) byte ^ _mask]),
  ];
  final seen = _count(traces);
  if (seen.contains(0) || seen[0] < 2 || copies.length != seen.length) {
    throw StateError('The scanner misses something: $seen');
  }

  await _publicApi(1);
  await _publicApi(2);
  _internals();
  await _steadyTiming();
  print('PASS no secret or share survives in memory');
}
