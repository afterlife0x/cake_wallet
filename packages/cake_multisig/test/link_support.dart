// An in-memory GroupLink pair for the group protocol tests.

import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:typed_data';

import 'package:cake_multisig/cake_multisig.dart';
import 'package:cake_nearby/cake_nearby.dart' show nearbyMaxMessage;

/// One end of an in-memory link. [tamper] may rewrite what this end sends.
class MemoryLink implements GroupLink {
  MemoryLink._(this._in, this._out, this.tamper);

  final Queue<Map<String, Object?>> _queue = Queue();
  final StreamController<Map<String, Object?>> _in, _out;
  final Map<String, Object?>? Function(Map<String, Object?>)? tamper;
  Completer<void>? _waiting;
  StreamSubscription<Map<String, Object?>>? _sub;
  int sent = 0, bytes = 0;

  static (MemoryLink, MemoryLink) pair(
      {Map<String, Object?>? Function(Map<String, Object?>)? tamperA}) {
    final ab = StreamController<Map<String, Object?>>(),
        ba = StreamController<Map<String, Object?>>();
    final a = MemoryLink._(ba, ab, tamperA), b = MemoryLink._(ab, ba, null);
    a._listen();
    b._listen();
    return (a, b);
  }

  void _listen() {
    _sub = _in.stream.listen((m) {
      _queue.add(m);
      _waiting?.complete();
      _waiting = null;
    });
  }

  @override
  Future<void> send(Map<String, Object?> message) async {
    final out = tamper == null ? message : tamper!(message);
    if (out == null) return;
    // The real link is cake_nearby: the message, as JSON, is encrypted and
    // base64-encoded into a frame of at most nearbyMaxMessage bytes.
    final boxed =
        base64.encode(Uint8List(utf8.encode(jsonEncode(message)).length + 16));
    final frame =
        utf8.encode(jsonEncode({'t': 'box', 'n': 4294967295, 'd': boxed}));
    if (frame.length > nearbyMaxMessage) {
      throw StateError('a ${message['t']} message is too large for cake_nearby '
          '(${frame.length} > $nearbyMaxMessage bytes)');
    }
    sent++;
    bytes += out.toString().length;
    // Messages travel as JSON on the real link.
    _out.add(Map.of(out));
  }

  @override
  Future<Map<String, Object?>> receive() async {
    while (_queue.isEmpty) {
      await (_waiting ??= Completer<void>()).future;
    }
    return _queue.removeFirst();
  }

  void close() => _sub?.cancel();
}
