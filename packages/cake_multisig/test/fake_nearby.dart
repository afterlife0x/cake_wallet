// An in-memory nearby radio: pairs of transports that connect once both ends
// started, carry bytes, and report the other end leaving. Everything above
// it (touch, pairing, codes, the verified channel, the sessions) is the real
// cake_nearby code.

import 'dart:async';
import 'dart:typed_data';

import 'package:cake_nearby/cake_nearby.dart';

class FakeRadio implements NearbyTransport {
  FakeRadio._();

  static (FakeRadio, FakeRadio) pair() {
    final a = FakeRadio._(), b = FakeRadio._();
    a._peer = b;
    b._peer = a;
    return (a, b);
  }

  late final FakeRadio _peer;
  final _events = StreamController<NearbyTransportEvent>.broadcast();
  final _incoming = StreamController<Uint8List>.broadcast();
  bool _started = false, _stopped = false;

  @override
  Stream<NearbyTransportEvent> get events => _events.stream;

  @override
  Stream<Uint8List> get incoming => _incoming.stream;

  @override
  Future<void> start({required bool discover}) async {
    _started = true;
    if (_peer._started && !_peer._stopped) {
      scheduleMicrotask(() {
        _events.add(NearbyTransportEvent.connected);
        _peer._events.add(NearbyTransportEvent.connected);
      });
    }
  }

  @override
  Future<void> send(Uint8List message) async {
    if (_stopped || _peer._stopped || !_peer._started) {
      throw StateError('not connected');
    }
    final copy = Uint8List.fromList(message);
    scheduleMicrotask(() => _peer._incoming.add(copy));
  }

  @override
  Future<void> stop() async {
    if (_stopped) return;
    _stopped = true;
    if (_peer._started && !_peer._stopped) {
      scheduleMicrotask(
          () => _peer._events.add(NearbyTransportEvent.disconnected));
    }
  }
}

/// Plays the user's part in a session: touches when the other device is
/// found, and answers the code comparison with [sameCode]. Records the code
/// shown.
class FakeUser {
  FakeUser(this.session, {this.sameCode = true}) {
    session.state.addListener(_onState);
    _onState();
  }

  final NearbySession session;
  final bool sameCode;
  List<int>? code;
  bool _touched = false, _answered = false;

  NearbyPhase get phase => session.state.value.phase;

  void _onState() {
    final state = session.state.value;
    if (state.phase == NearbyPhase.found && !_touched) {
      _touched = true;
      scheduleMicrotask(session.touchManually);
    }
    if (state.phase == NearbyPhase.verify && !_answered && state.code != null) {
      _answered = true;
      code = state.code;
      scheduleMicrotask(() => session.answerCode(sameCode));
    }
  }
}
