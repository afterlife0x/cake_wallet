import "dart:async";
import "dart:convert";

import "package:cake_nearby/src/transport.dart";
import "package:flutter/foundation.dart";
import "package:nearby_protocol/nearby_protocol.dart";

/// What the user is currently doing in a nearby session.
enum NearbyPhase { searching, found, linking, verify, working, done, failed }

@immutable
class NearbyState {
  const NearbyState(this.phase, {this.code, this.failure, this.detail});
  final NearbyPhase phase;

  /// The verification code, during [NearbyPhase.verify].
  final List<int>? code;

  /// Why the session stopped, in [NearbyPhase.failed].
  final NearbyFailure? failure;

  /// The feature's own reason, see [NearbyException.detail].
  final String? detail;
}

/// One nearby interaction: find the other device, wait until both users touch
/// their phones together, pair with a verification code, then run [protocol]
/// over the encrypted channel.
///
/// The touch is a usability gate that makes the session start only when the
/// phones are together. Security does not depend on it; it comes from the code
/// comparison in [NearbyPairing].
class NearbySession {
  NearbySession({
    required this.role,
    required this.purpose,
    NearbyTransport? transport,
    this.touchWindow = const Duration(milliseconds: 1500),
    this.timeout = const Duration(minutes: 2),
  }) : _transport = transport ?? NearbyPlatformTransport();

  final NearbyRole role;
  final String purpose;
  final Duration touchWindow;
  final Duration timeout;
  final NearbyTransport _transport;

  final _state = ValueNotifier(const NearbyState(NearbyPhase.searching));
  ValueListenable<NearbyState> get state => _state;

  final _forPairing = StreamController<Uint8List>();
  final _connected = Completer<void>();
  final _touched = Completer<void>();
  Completer<bool>? _codeAnswer;
  NearbyVerifiedChannel? _channel;
  NearbyFailure? _failure;
  String? _detail;
  DateTime? _localTouch;
  DateTime? _peerTouch;

  /// This phone's user chose "connect without touching", and the other's.
  bool _localManual = false, _peerManual = false;
  bool _started = false;
  bool _closing = false;
  int _beforePairing = 0;

  /// Frames the other device may send before the touch completes: the
  /// pairing's first message and an abort. More is a flood.
  static const _maxBeforePairing = 8;

  /// The user's answer to "do both screens show the same code?".
  void answerCode(bool matches) {
    final answer = _codeAnswer;
    if (answer != null && !answer.isCompleted) answer.complete(matches);
  }

  /// Starts without the touch gesture, for devices or cases where it fails.
  /// The other device must still touch or confirm too.
  void touchManually() {
    _localManual = true;
    _touch();
  }

  Future<void> cancel() => _stop(NearbyFailure.cancelled, notify: true);

  /// Tells the session that the protocol reached its end: from now on the
  /// other device closing the link is the normal end, not a failure. A
  /// protocol calls this just before sending, or just after receiving, its
  /// last message, since the other side may close right after.
  void expectClose() => _closing = true;

  /// Runs the whole session. Completes normally when [protocol] finished, or
  /// throws a [NearbyException].
  Future<void> run(Future<void> Function(NearbyVerifiedChannel channel) protocol) async {
    if (_started) throw StateError("A NearbySession runs once.");
    _started = true;
    _check();
    if (timeout <= Duration.zero) {
      throw ArgumentError.value(timeout, "timeout");
    }
    final deadline = Timer(timeout, () => _stop(NearbyFailure.timeout, notify: true));
    StreamSubscription<NearbyTransportEvent>? events;
    StreamSubscription<Uint8List>? incoming;
    void disconnected() {
      if (!_closing && _state.value.phase != NearbyPhase.done) {
        unawaited(_stop(NearbyFailure.disconnected, notify: false, remote: true));
      }
      if (!_forPairing.isClosed) {
        unawaited(_forPairing.close());
      }
    }

    try {
      events = _transport.events.listen(
        _onEvent,
        onError: (Object _) => disconnected(),
        onDone: disconnected,
      );
      incoming = _transport.incoming.listen(
        _onMessage,
        onError: (Object _) => disconnected(),
        onDone: disconnected,
      );
      await _await(_transport.start(discover: role == NearbyRole.initiator));
      await _await(_connected.future);
      _set(NearbyPhase.found);
      unawaited(NearbyHaptics.play(NearbyHaptics.approach));
      // A touch made just before the link connected still counts.
      if (_localTouch != null) await _await(_sendTouch());
      await _await(_touched.future);
      _set(NearbyPhase.linking);
      unawaited(NearbyHaptics.play(NearbyHaptics.connect));
      final channel = await NearbyPairing.pair(
        channel: _PairingChannel(_forPairing.stream, _transport),
        role: role,
        purpose: purpose,
        timeout: timeout,
        confirm: (code) {
          _codeAnswer = Completer<bool>();
          _set(NearbyPhase.verify, code: code);
          return _codeAnswer!.future;
        },
      );
      _channel = channel;
      _check();
      _set(NearbyPhase.working);
      await protocol(channel);
      // The protocol may have read its last message after the other device
      // already closed; that close was then the normal end.
      if (_closing && _failure == NearbyFailure.disconnected) _failure = null;
      _check();
      _set(NearbyPhase.done);
      unawaited(NearbyHaptics.play(NearbyHaptics.success));
    } on NearbyException catch (error) {
      // A feature error with a detail was already reported to the other
      // device over the verified channel; an abort sent now could overtake it.
      await _stop(
        error.failure,
        notify: error.failure != NearbyFailure.cancelled && error.detail == null,
        detail: error.detail,
      );
      throw NearbyException(_failure ?? error.failure, detail: _detail);
    } catch (_) {
      await _stop(NearbyFailure.operation, notify: true);
      throw const NearbyException(NearbyFailure.operation);
    } finally {
      deadline.cancel();
      // Release all owners even if one driver's cleanup fails. A late stop
      // must not change the result of an already acknowledged transfer.
      Future<void> finish(Future<void> Function() action) async {
        try {
          await action().timeout(const Duration(seconds: 2));
        } catch (_) {
          debugPrint("Nearby transport cleanup did not complete.");
        }
      }

      await Future.wait([
        if (events != null) finish(events.cancel),
        if (incoming != null) finish(incoming.cancel),
        if (_channel != null) finish(_channel!.close),
        finish(_transport.stop),
      ]);
    }
  }

  void _set(NearbyPhase phase, {List<int>? code}) {
    if (_failure != null) return;
    _state.value = NearbyState(phase, code: code);
  }

  void _check() {
    final failure = _failure;
    if (failure != null) throw NearbyException(failure);
  }

  Future<T> _await<T>(Future<T> future) async {
    final stopped = Completer<T>();
    void watch() {
      final failure = _failure;
      if (failure != null && !stopped.isCompleted) stopped.completeError(NearbyException(failure));
    }

    _state.addListener(watch);
    watch();
    try {
      return await Future.any([future, stopped.future]);
    } finally {
      _state.removeListener(watch);
    }
  }

  Future<void> _stop(
    NearbyFailure failure, {
    required bool notify,
    String? detail,
    bool remote = false,
  }) async {
    if (_failure != null || _state.value.phase == NearbyPhase.done) return;
    _failure = failure;
    _detail = detail;
    // When the other device left, what it sent before (a last message, an
    // abort with its reason) is still delivered to the protocol: closing the
    // incoming stream ends the channel after those messages. A local failure
    // stops the channel at once.
    if (!remote) _channel?.fail(failure);
    // Wakes a pairing that is still waiting for the other device.
    if (!_forPairing.isClosed) unawaited(_forPairing.close());
    answerCode(false);
    _state.value = NearbyState(NearbyPhase.failed, failure: failure, detail: detail);
    if (failure != NearbyFailure.cancelled) unawaited(NearbyHaptics.play(NearbyHaptics.error));
    if (notify && _connected.isCompleted) {
      try {
        await _transport
            .send(Uint8List.fromList(utf8.encode(jsonEncode({"t": "abort"}))))
            .timeout(const Duration(seconds: 1));
      } catch (_) {
        // Cancellation is local even if the peer has already left.
      }
    }
  }

  void _onEvent(NearbyTransportEvent event) {
    switch (event) {
      case NearbyTransportEvent.connected:
        if (!_connected.isCompleted) _connected.complete();
      case NearbyTransportEvent.disconnected:
        if (_state.value.phase != NearbyPhase.done && !_closing) {
          _stop(NearbyFailure.disconnected, notify: false, remote: true);
        }
      case NearbyTransportEvent.unavailable:
        _stop(NearbyFailure.disconnected, notify: false);
      case NearbyTransportEvent.touched:
        _touch();
    }
  }

  void _touch() {
    if (_touched.isCompleted) return;
    _localTouch = DateTime.now();
    if (_connected.isCompleted) _sendTouch();
    _evaluateTouch();
  }

  Future<void> _sendTouch() => _transport
      .send(Uint8List.fromList(utf8.encode(jsonEncode({"t": "touch", "manual": _localManual}))))
      .catchError((Object _) {});

  /// Each user must act for this session: touch the phones together, or
  /// connect without touching. A deliberate choice to connect counts whenever
  /// it was made; a movement of this phone counts only with the other's touch
  /// (within [touchWindow]) or after the other chose to connect, never from
  /// long before, when this user was not confirming anything.
  void _evaluateTouch() {
    final local = _localTouch;
    final peer = _peerTouch;
    if (local == null || peer == null || _touched.isCompleted) return;
    final together = local.difference(peer).abs() <= touchWindow;
    final afterPeerChose = _peerManual && !local.isBefore(peer);
    if (together || afterPeerChose || _localManual) _touched.complete();
  }

  void _onMessage(Uint8List data) {
    // Nothing larger than a frame is ever legitimate.
    if (data.length > nearbyMaxMessage) {
      unawaited(_stop(NearbyFailure.protocol, notify: true));
      return;
    }
    // Touch signals belong to the session; everything else to the pairing.
    try {
      final value = jsonDecode(utf8.decode(data));
      if (value is Map && value["t"] == "abort" && !_touched.isCompleted) {
        unawaited(_stop(NearbyFailure.cancelled, notify: false, remote: true));
        return;
      }
      if (value is Map && value["t"] == "touch") {
        if (!_touched.isCompleted) {
          _peerTouch = DateTime.now();
          if (value["manual"] == true) _peerManual = true;
          _evaluateTouch();
        }
        return;
      }
    } on FormatException {
      // Pairing rejects malformed data itself.
    }
    // Until the touch completes nobody reads these frames: bound them.
    if (!_touched.isCompleted && ++_beforePairing > _maxBeforePairing) {
      unawaited(_stop(NearbyFailure.protocol, notify: true));
      return;
    }
    if (!_forPairing.isClosed) _forPairing.add(data);
  }
}

class _PairingChannel implements NearbyChannel {
  _PairingChannel(this.incoming, this._transport);
  @override
  final Stream<Uint8List> incoming;
  final NearbyTransport _transport;
  @override
  Future<void> send(Uint8List message) => _transport.send(message);
}
