import "dart:async";

import "package:cake_nearby/cake_nearby.dart";
import "package:flutter/foundation.dart";
import "package:flutter/material.dart";
import "package:flutter/services.dart";
import "package:flutter_test/flutter_test.dart";

/// A transport that never finds the other phone: the experience stays on
/// the searching screen.
class _Idle implements NearbyTransport {
  final _events = StreamController<NearbyTransportEvent>.broadcast();
  final _incoming = StreamController<Uint8List>.broadcast();
  @override
  Stream<NearbyTransportEvent> get events => _events.stream;
  @override
  Stream<Uint8List> get incoming => _incoming.stream;
  @override
  Future<void> start({required bool discover}) async {}
  @override
  Future<void> send(Uint8List message) async {}
  @override
  Future<void> stop() async {}
}

final _labels = NearbyLabels(
  searching: "Searching",
  searchingHint: "Hint",
  found: "Found",
  foundHint: "Touch",
  connectManually: "Manual",
  linking: "Linking",
  verifyTitle: "Verify",
  verifyHint: "Compare",
  codesMatch: "Match",
  codesDiffer: "Differ",
  waitingForOther: "Waiting",
  working: "Working",
  done: "Done",
  doneHint: "",
  close: "Close",
  cancel: "Cancel",
  failure: (_, __) => "Failed",
);

/// Shows the experience on a phone of [size] logical pixels at [ratio], with
/// [top] of status bar, and returns what onFinished received.
Future<List<bool>> _show(
  WidgetTester tester, {
  required double ratio,
  required double top,
  Size size = const Size(393, 852),
}) async {
  tester.view.devicePixelRatio = ratio;
  tester.view.physicalSize = size * ratio;
  tester.view.padding = FakeViewPadding(top: top * ratio, bottom: 34 * ratio);
  tester.view.viewPadding = FakeViewPadding(top: top * ratio, bottom: 34 * ratio);
  addTearDown(tester.view.reset);
  final finished = <bool>[];
  final session = NearbySession(
    role: NearbyRole.responder,
    purpose: "test.platform/1",
    transport: _Idle(),
  );
  await tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: TextButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (page) => NearbyExperience(
                    session: session,
                    labels: _labels,
                    protocol: null,
                    onFinished: (done) {
                      finished.add(done);
                      Navigator.of(page).pop();
                    },
                  ),
                ),
              ),
              child: const Text("open"),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text("open"));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 600));
  return finished;
}

/// The band of the top-edge light: the only ShaderMask of the experience.
double _bandHeight(WidgetTester tester) =>
    tester.getSize(find.descendant(of: find.byType(NearbyExperience), matching: find.byType(ShaderMask))).height;

Finder _inExperience(Finder finder) => find.descendant(of: find.byType(NearbyExperience), matching: finder);

Future<void> _close(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 1));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets("iPhone: the tree and the edge band are as before", (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    try {
      // Dynamic Island, notch and square display: 55, 47 and 18 pt corners.
      for (final (top, ratio, band) in [(59.0, 3.0, 375.0), (47.0, 3.0, 367.0), (20.0, 2.0, 338.0)]) {
        await _show(tester, ratio: ratio, top: top);
        expect(_bandHeight(tester), band);
        expect(_inExperience(find.byType(PopScope<Object?>)), findsNothing);
        expect(_inExperience(find.byType(AnnotatedRegion<SystemUiOverlayStyle>)), findsNothing);
        await _close(tester);
      }
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets("Android: the band ends on a whole pixel at any ratio", (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
      for (final ratio in [2.0, 2.625, 2.75, 3.0, 3.5, 2.8125]) {
        await _show(tester, ratio: ratio, top: 49.5);
        final band = _bandHeight(tester);
        expect(band * ratio, closeTo((band * ratio).roundToDouble(), 1e-6), reason: "ratio $ratio");
        // No display corner reported: the gentle curve of square displays.
        expect(band, lessThanOrEqualTo(338));
        expect(band, greaterThan(338 - 1 / ratio));
        await _close(tester);
      }
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets("Android: dark system bars, and back closes like the close button", (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
      final finished = await _show(tester, ratio: 2.75, top: 49.5);
      final region = tester.widget<AnnotatedRegion<SystemUiOverlayStyle>>(
        _inExperience(find.byType(AnnotatedRegion<SystemUiOverlayStyle>)).first,
      );
      expect(region.value.systemNavigationBarContrastEnforced, isFalse);
      expect(region.value.systemNavigationBarIconBrightness, Brightness.light);
      expect(region.value.statusBarIconBrightness, Brightness.light);
      // iPhone-only field left alone.
      expect(region.value.statusBarBrightness, isNull);
      expect(await tester.binding.handlePopRoute(), isTrue);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(finished, [false]);
      expect(find.byType(NearbyExperience), findsNothing);
      await _close(tester);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });
}
