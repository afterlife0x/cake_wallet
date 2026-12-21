// NodeConnection against a local HTTP server that misbehaves.

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:cake_multisig/cake_multisig.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

void main() {
  setUpAll(loadLibrary);

  NodeRequest request() => NodeRequest(route: 'json_rpc', body: Uint8List(2));

  test('a node cannot redirect the wallet elsewhere', () async {
    final elsewhere = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    var reached = false;
    elsewhere.listen((r) {
      reached = true;
      r.response.close();
    });
    final node = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    node.listen((r) {
      r.response
        ..statusCode = HttpStatus.temporaryRedirect
        ..headers.set('location', 'http://127.0.0.1:${elsewhere.port}/json_rpc')
        ..close();
    });
    final connection =
        NodeConnection(Uri.parse('http://127.0.0.1:${node.port}/'));
    final response = await connection.call(request());
    expect(response.status, HttpStatus.temporaryRedirect);
    expect(reached, isFalse);
    connection.close();
    await node.close(force: true);
    await elsewhere.close(force: true);
  });

  test('a node that never answers is hung up on at the deadline', () async {
    // Accepts the connection, reads the request, never sends headers.
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final closed = Completer<void>();
    server.listen((socket) {
      socket.listen((_) {}, onDone: () {
        if (!closed.isCompleted) closed.complete();
      }, onError: (Object _) {
        if (!closed.isCompleted) closed.complete();
      });
    });
    final connection = NodeConnection(
        Uri.parse('http://127.0.0.1:${server.port}/'),
        requestTimeout: const Duration(seconds: 1));
    final response = await connection.call(request());
    expect(response.error, isNotNull);
    // The request was aborted: the node sees the connection close.
    await closed.future.timeout(const Duration(seconds: 5));
    connection.close();
    await server.close();
  });

  test('a node that trickles bytes cannot hold a request open', () async {
    final node = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final timers = <Timer>[];
    final closed = Completer<void>();
    node.listen((r) {
      r.response.bufferOutput = false;
      r.response.contentLength = 1000000;
      // Completes (with an error) once the client drops the connection.
      r.response.done.then((_) {}, onError: (Object _) {}).whenComplete(() {
        if (!closed.isCompleted) closed.complete();
      });
      timers.add(Timer.periodic(const Duration(milliseconds: 100), (_) {
        try {
          r.response.add([32]);
        } catch (_) {}
      }));
    });
    final connection = NodeConnection(
        Uri.parse('http://127.0.0.1:${node.port}/'),
        requestTimeout: const Duration(seconds: 1));
    final watch = Stopwatch()..start();
    final response = await connection.call(request());
    expect(response.error, isNotNull);
    expect(watch.elapsed, lessThan(const Duration(seconds: 5)));
    // The request was cancelled, not abandoned: its connection is gone.
    await closed.future.timeout(const Duration(seconds: 5));
    for (final t in timers) {
      t.cancel();
    }
    connection.close();
    await node.close(force: true);
  });
}
