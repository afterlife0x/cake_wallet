import "package:flutter/foundation.dart";
import "package:flutter_test/flutter_test.dart";
import "package:guardian_transfer/guardian_transfer.dart";
import "package:guardian_transfer/src/guardian_qr.dart";
import "package:qr/qr.dart";

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final calls = <String>[];

  setUp(() {
    calls.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(GuardianTransfer.channel, (call) async {
      calls.add(call.method);
      switch (call.method) {
        case "available":
          return true;
        case "authorize":
          return true;
        default:
          return null;
      }
    });
  });

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(GuardianTransfer.channel, null);
  });

  test("Android asks the plugin for availability, authorization and session end", () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    expect(await GuardianTransfer.available, isTrue);
    expect(await GuardianTransfer.authorize(reason: "Test"), isTrue);
    // The Dart session now covers further requests without another prompt.
    expect(await GuardianTransfer.authorize(), isTrue);
    GuardianTransfer.endSession();
    await Future<void>.delayed(Duration.zero);
    expect(calls, ["available", "authorize", "endSession"]);
    expect(GuardianTransfer.canOpenQrImage, isFalse);
  });

  test("Other platforms never reach the channel", () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    expect(await GuardianTransfer.authorize(), isFalse);
    GuardianTransfer.endSession();
    await Future<void>.delayed(Duration.zero);
    expect(calls, isEmpty);
    expect(GuardianTransfer.canOpenQrImage, isFalse);
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    expect(GuardianTransfer.canOpenQrImage, isTrue);
  });

  testWidgets("Android QR image: PNG, error correction M, 4-module quiet zone, 8 px per module",
      (tester) async {
    const text = "cake-guardian.1.offer.AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA";
    final png = (await tester.runAsync(() => renderGuardianQr(text)))!;
    expect(png.sublist(0, 8), [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]);
    final modules =
        QrImage(QrCode.fromData(data: text, errorCorrectLevel: QrErrorCorrectLevel.M)).moduleCount;
    final header = ByteData.sublistView(png, 16, 24);
    expect(header.getUint32(0), (modules + 8) * 8);
    expect(header.getUint32(4), (modules + 8) * 8);
    // The longest packet the channel accepts still fits.
    final longest = "cake-guardian.1.deposit-reply.${"A" * (2200 - 30)}";
    expect(longest.length, 2200);
    expect(await tester.runAsync(() => renderGuardianQr(longest)), isNotNull);
  });

  test("Nearby local names are limited to 64 characters, as the native adapters count them", () {
    // 33 emoji are 66 UTF-16 units but 33 characters: accepted (the field shows 33/64).
    final emoji = "\u{1F600}" * 33;
    expect(emoji.length, 66);
    expect(GuardianNearby.acceptedName(emoji), emoji);
    // A family emoji (one grapheme of 11 UTF-16 units) counts once.
    final family = "\u{1F468}\u200D\u{1F469}\u200D\u{1F467}\u200D\u{1F466}";
    expect(GuardianNearby.acceptedName(family * 64), family * 64);
    expect(GuardianNearby.acceptedName(family * 65), isNull);
    expect(GuardianNearby.acceptedName("a" * 64), "a" * 64);
    expect(GuardianNearby.acceptedName("a" * 65), isNull);
    expect(GuardianNearby.acceptedName("  Ana  "), "Ana");
    expect(GuardianNearby.acceptedName("   "), isNull);
  });
}
