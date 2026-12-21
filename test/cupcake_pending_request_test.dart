import 'dart:convert';

import 'package:cake_wallet/generated/i18n.dart';
import 'package:cake_wallet/locales/locale.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:guardian_transfer/guardian_transfer.dart';
import 'package:guardian_transfer/guardian_link.dart';
import 'package:cake_wallet/src/screens/guardian_recovery/cupcake_custody_wizard.dart';
import 'package:cake_wallet/view_model/guardian_backup_view_model.dart';

void main() {
  final offerPacket = 'cake-guardian.1.offer.${base64Encode(List.generate(36, (i) => 255 - i))}';
  final depositPacket = 'cake-guardian.1.deposit-reply.${base64Encode(List.filled(215, 250))}';

  test('Guardian URLs round trip only canonical invitations and encrypted deposits', () {
    for (final packet in [offerPacket, depositPacket]) {
      final link = GuardianLink.fromPacket(packet)!;
      expect(GuardianLink.packet(link), packet);
      for (final bad in [
        '$link?',
        '$link/',
        '$link=',
        '$link#x',
        link.replaceFirst('import', 'foreign')
      ]) {
        expect(GuardianLink.packet(bad), isNull);
      }
    }
    for (final packet in [
      offerPacket.replaceFirst('offer', 'receipt'),
      offerPacket.substring(0, offerPacket.length - 4),
      'plaintext'
    ]) {
      expect(GuardianLink.fromPacket(packet), isNull);
    }
  });

  testWidgets('Cake copies and opens the same invitation link on a small iPhone screen',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(375, 667);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final links = <String>[];
    messenger.setMockMethodCallHandler(GuardianTransfer.channel, (call) async {
      switch (call.method) {
        case 'qr':
          return base64Decode(
              'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+a3ioAAAAASUVORK5CYII=');
        case 'fingerprint':
          return '0123456789abcdef' * 4;
        case 'copy':
          links.add(call.arguments['text'] as String);
          return null;
        case 'openLink':
          links.add(call.arguments['text'] as String);
          return true;
        default:
          fail('Unexpected operation ${call.method}');
      }
    });
    addTearDown(() => messenger.setMockMethodCallHandler(GuardianTransfer.channel, null));
    await tester.pumpWidget(MaterialApp(
        localizationsDelegates: localizationDelegates,
        supportedLocales: S.delegate.supportedLocales,
        locale: const Locale('en'),

        home: Builder(
            builder: (c) => Scaffold(
                    body: TextButton(
                  onPressed: () => GuardianTransfer.show(c, 'Custody invitation', offerPacket),
                  child: const Text('Invite'),
                )))));
    await tester.tap(find.text('Invite'));
    await tester.pumpAndSettle();
    final qrBottom = tester.getBottomLeft(find.byType(Image)).dy;
    expect(qrBottom, lessThan(tester.getTopLeft(find.text('Share link')).dy));
    for (final action in ['Copy link', 'Open in Cupcake']) {
      expect(find.ancestor(of: find.text(action), matching: find.bySubtype<OutlinedButton>()),
          findsOneWidget);
      await tester.ensureVisible(find.text(action));
      await tester.tap(find.text(action));
      await tester.pump();
    }
    expect(links, [GuardianLink.fromPacket(offerPacket), GuardianLink.fromPacket(offerPacket)]);
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  testWidgets('opening links previews expiry, reuse and cancellation without importing',
      (tester) async {
    final nav = GlobalKey<NavigatorState>();
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final calls = <String>[];
    var status = 'offer';
    messenger.setMockMethodCallHandler(GuardianTransfer.channel, (call) async {
      calls.add(call.method);
      if (call.method == 'inspectImport') {
        if (status == 'expired') throw PlatformException(code: 'expired');
        return {'kind': status, if (status == 'used') 'id': '00' * 16};
      }
      if (call.method == 'fingerprint') return '0123456789abcdef' * 4;
      fail('Unexpected operation ${call.method}');
    });
    addTearDown(() => messenger.setMockMethodCallHandler(GuardianTransfer.channel, null));
    await tester.pumpWidget(MaterialApp(
        localizationsDelegates: localizationDelegates,
        supportedLocales: S.delegate.supportedLocales,
        locale: const Locale('en'),
        navigatorKey: nav, home: const Scaffold()));
    Future<void> open(String packet) async {
      GuardianSetupPage.openLink(
          nav.currentState!, (_) async => null, GuardianLink.fromPacket(packet)!);
      await tester.pumpAndSettle();
    }

    for (final state in ['offer', 'deposit', 'used', 'expired']) {
      status = state;
      await open(state == 'deposit' ? depositPacket : offerPacket);
      if (state == 'offer') expect(find.text('Create reply'), findsOneWidget);
      if (state == 'deposit') {
        expect(find.text('Delivery code'), findsOneWidget);
        expect(tester.widget<FilledButton>(find.bySubtype<FilledButton>()).onPressed, isNull);
      }
      if (state == 'used') expect(find.text('View saved Guardian'), findsOneWidget);
      if (state == 'expired') expect(find.textContaining('has expired'), findsOneWidget);
      nav.currentState!.pop();
      await tester.pumpAndSettle();
    }
    expect(calls.where((m) => m == 'accept' || m == 'answerOffer'), isEmpty);
  });

  testWidgets('pasting a public reply in Cake reads the clipboard only on request', (tester) async {
    const reply = 'cake-guardian.1.custody-key.synthetic';
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    var reads = 0;
    String? received;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.getData') {
        reads++;
        return {'text': reply};
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(SystemChannels.platform, null));
    await tester.pumpWidget(MaterialApp(
        localizationsDelegates: localizationDelegates,
        supportedLocales: S.delegate.supportedLocales,
        locale: const Locale('en'),

        home: Builder(
            builder: (c) => Scaffold(
                    body: TextButton(
                  onPressed: () async {
                    received = await GuardianTransfer.read(c, 'custody-key', (_) async => null);
                  },
                  child: const Text('Receive reply'),
                )))));
    await tester.tap(find.text('Receive reply'));
    await tester.pumpAndSettle();
    expect(reads, 0);
    await tester.tap(find.text('Paste from clipboard'));
    await tester.pumpAndSettle();
    expect(reads, 1);
    expect(received, reply);
  });

  testWidgets('SE wizard keeps copy visible and takes the next link in the same setup',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(375, 667);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const response = 'cake-guardian.1.custody-key.synthetic';
    final nav = GlobalKey<NavigatorState>();
    final calls = <String>[];
    var saveAttempt = 0;
    messenger.setMockMethodCallHandler(GuardianTransfer.channel, (call) async {
      calls.add(call.method);
      switch (call.method) {
        case 'inspectImport':
          if (call.arguments['text'] == depositPacket)
            expect(call.arguments['expectedReply'], response);
          return {'kind': call.arguments['text'] == offerPacket ? 'offer' : 'deposit'};
        case 'answerOffer':
          return response;
        case 'qr':
          return base64Decode(
              'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+a3ioAAAAASUVORK5CYII=');
        case 'fingerprint':
          return '0123456789abcdef' * 4;
        case 'copy':
          expect(call.arguments['text'], response);
          return null;
        case 'setupProgress':
          return null;
        case 'accept':
          expect(call.arguments['text'], depositPacket);
          expect(call.arguments['name'], 'Alice');
          if (saveAttempt++ == 0) throw PlatformException(code: 'authentication');
          return 'cake-guardian.1.receipt.synthetic';
        default:
          fail('Unexpected operation ${call.method}');
      }
    });
    addTearDown(() => messenger.setMockMethodCallHandler(GuardianTransfer.channel, null));
    await tester.pumpWidget(MaterialApp(
        localizationsDelegates: localizationDelegates,
        supportedLocales: S.delegate.supportedLocales,
        locale: const Locale('en'),

        navigatorKey: nav,
        home: const Scaffold(),
        builder: (c, child) => MediaQuery(
            data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(1.3)), child: child!)));
    Future<void> open(String packet) async {
      GuardianSetupPage.openLink(
          nav.currentState!, (_) async => null, GuardianLink.fromPacket(packet)!);
      await tester.pumpAndSettle();
    }

    await open(offerPacket);
    await tester.tap(find.text('Create reply'));
    await tester.pumpAndSettle();
    expect(find.text('Reply to Cake Wallet'), findsOneWidget);
    expect(find.text('Reply code'), findsOneWidget);
    expect(find.text('Copy message').hitTestable(), findsOneWidget);
    expect(find.text('Continue').hitTestable(), findsOneWidget);
    await tester.tap(find.text('Copy message'));
    await tester.pumpAndSettle();
    expect(find.text('Copied · Copy again'), findsOneWidget);
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(find.text('Receive the encrypted Guardian'), findsOneWidget);
    await open(depositPacket);
    expect(find.text('Verify and save Guardian'), findsOneWidget);
    expect(find.byType(GuardianSetupPage, skipOffstage: false), findsOneWidget);
    expect(calls.where((m) => m == 'accept'), isEmpty);
    await tester.ensureVisible(find.byType(CheckboxListTile));
    await tester.tap(find.byType(CheckboxListTile));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.byType(TextField), 100,
        scrollable: find.byType(Scrollable).first);
    await tester.enterText(find.byType(TextField), 'Alice');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save Guardian'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Device verification did not finish').hitTestable(), findsOneWidget);
    expect(find.text('Guardian saved'), findsNothing);
    await tester.tap(find.text('Save Guardian'));
    await tester.pumpAndSettle();
    expect(find.text('Guardian saved'), findsOneWidget);
    expect(find.text('Copy message').hitTestable(), findsOneWidget);
    expect(find.text('Done').hitTestable(), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  testWidgets('Cupcake returns to the waiting step after copying a reply and switching apps',
      (tester) async {
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const pending = 'cake-guardian.1.custody-key.synthetic';
    final checkpoints = <String>[];
    messenger.setMockMethodCallHandler(GuardianTransfer.channel, (call) async {
      if (call.method == 'qr')
        return base64Decode(
            'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+a3ioAAAAASUVORK5CYII=');
      if (call.method == 'fingerprint') return '0123456789abcdef' * 4;
      if (call.method == 'setupProgress') {
        expect(call.arguments['text'], pending);
        expect(call.arguments['waiting'], true);
      }
      checkpoints.add(call.method);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(GuardianTransfer.channel, null));
    await tester.pumpWidget(MaterialApp(
        localizationsDelegates: localizationDelegates,
        supportedLocales: S.delegate.supportedLocales,
        locale: const Locale('en'),

        home: GuardianSetupPage(scan: (_) async => null, pendingReply: pending, waiting: false)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Copy message'));
    await tester.pumpAndSettle();
    expect(checkpoints, ['copy', 'setupProgress']);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(find.text('Step 3 of 4'), findsOneWidget);
    await tester.tap(find.text('Show reply again'));
    await tester.pumpAndSettle();
    expect(find.text('Reply to Cake Wallet'), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  testWidgets('a short app switch keeps the Guardian session and a long absence ends it',
      (tester) async {
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    var prompts = 0;
    messenger.setMockMethodCallHandler(GuardianTransfer.channel, (call) async {
      if (call.method == 'authorize') prompts++;
      return true;
    });
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    var time = DateTime(2026, 1, 1, 12);
    GuardianTransfer.now = () => time;
    GuardianTransfer.endSession();
    addTearDown(() {
      messenger.setMockMethodCallHandler(GuardianTransfer.channel, null);
      GuardianTransfer.now = DateTime.now;
      GuardianTransfer.endSession();
    });
    void leaveAndReturn(Duration away) {
      for (final state in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      time = time.add(away);
      for (final state in [
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
    }

    expect(await GuardianTransfer.authorize(), isTrue);
    expect(await GuardianTransfer.authorize(), isTrue);
    expect(prompts, 1);

    // Face ID only makes the app inactive; switching to Cake Wallet and back
    // during setup is a short absence. Neither asks again.
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    leaveAndReturn(const Duration(minutes: 1));
    expect(await GuardianTransfer.authorize(), isTrue);
    expect(prompts, 1);

    leaveAndReturn(GuardianTransfer.sessionTimeout + const Duration(seconds: 1));
    expect(await GuardianTransfer.authorize(), isTrue);
    expect(prompts, 2);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('without a device passcode, authorizing tells the user instead of doing nothing',
      (tester) async {
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final requests = <Object?>[];
    messenger.setMockMethodCallHandler(GuardianTransfer.channel, (call) async {
      if (call.method != 'authorize') return null;
      requests.add(call.arguments);
      throw PlatformException(code: 'passcodeNotSet');
    });
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    GuardianTransfer.endSession();
    addTearDown(() {
      messenger.setMockMethodCallHandler(GuardianTransfer.channel, null);
      GuardianTransfer.endSession();
    });
    late BuildContext context;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: Builder(builder: (c) {
        context = c;
        return const SizedBox();
      })),
    ));

    expect(await GuardianTransfer.authorizeIn(context, reason: 'Use multisig'), isFalse);
    await tester.pump();
    expect(requests, [
      {'reason': 'Use multisig'}
    ]);
    expect(find.text(lookupGuardianLocalizations(const Locale('en')).couldNotCompleteAction),
        findsOneWidget);

    // Without a context nothing is shown, and the answer is the same.
    expect(await GuardianTransfer.authorize(), isFalse);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('an expired Cake invitation offers replacement and cannot be shared', (tester) async {
    final expired = 'cake-guardian.1.offer.${base64Encode(List.filled(36, 0))}';
    var restarts = 0;
    await tester.pumpWidget(MaterialApp(
        localizationsDelegates: localizationDelegates,
        supportedLocales: S.delegate.supportedLocales,
        locale: const Locale('en'),

        home: Scaffold(
            body: CupcakeCustodyWizard(
                name: 'Alice',
                step: CupcakeStep.invite,
                invitation: expired,
                packet: expired,
                busy: false,
                error: null,
                onShared: () {
                  fail('expired invitation advanced');
                },
                onInput: (_) {},
                onShowAgain: () {},
                onClose: () {},
                onRestart: () {
                  restarts++;
                },
                canShowAgain: false))));
    expect(find.textContaining('Invitation expired.'), findsOneWidget);
    expect(find.text('Copy link'), findsNothing);
    await tester.tap(find.text('New invitation'));
    expect(restarts, 1);
  });

  testWidgets('duplicate backup leads to the existing Guardian and its actual import history',
      (tester) async {
    final nav = GlobalKey<NavigatorState>();
    final id = '01' * 16;
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(GuardianTransfer.channel, (call) async {
      switch (call.method) {
        case 'inspectImport':
          return {'kind': 'deposit'};
        case 'fingerprint':
          return '0123456789abcdef' * 4;
        case 'accept':
          throw PlatformException(code: 'sameBackup', details: id);
        case 'list':
          return {id: 'Custodian test'};
        case 'importDates':
          return {id: 1700000000000};
        case 'pending':
          return [];
        default:
          fail('Unexpected operation ${call.method}');
      }
    });
    addTearDown(() => messenger.setMockMethodCallHandler(GuardianTransfer.channel, null));
    await tester.pumpWidget(MaterialApp(
        localizationsDelegates: localizationDelegates,
        supportedLocales: S.delegate.supportedLocales,
        locale: const Locale('en'),
        navigatorKey: nav, home: const Scaffold()));
    GuardianSetupPage.openLink(
        nav.currentState!, (_) async => null, GuardianLink.fromPacket(depositPacket)!);
    await tester.pumpAndSettle();
    await tester.tap(find.byType(CheckboxListTile));
    await tester.enterText(find.byType(TextField), 'Test');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save Guardian'));
    await tester.pumpAndSettle();
    expect(find.text('Save Guardian'), findsNothing);
    expect(find.textContaining('already holds a Guardian'), findsOneWidget);
    await tester.tap(find.text('View saved Guardian'));
    await tester.pumpAndSettle();
    expect(find.text('Custodian test'), findsOneWidget);
    expect(find.text('Guardian details'), findsOneWidget);
    expect(find.textContaining('Imported ·'), findsOneWidget);
    expect(find.textContaining('Date not recorded'), findsNothing);
  });

  testWidgets('pending setups start collapsed and saved Guardians show their Cake Wallet origin',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(375, 667);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(GuardianTransfer.channel, (call) async {
      switch (call.method) {
        case 'list':
          return {'0000000000000001': 'Alice'};
        case 'importDates':
          return <String, int>{};
        case 'pending':
          return List.generate(5, (i) => {'id': i.toString().padLeft(8, '0'), 'expired': i == 4});
        default:
          fail('Unexpected operation ${call.method}');
      }
    });
    addTearDown(() => messenger.setMockMethodCallHandler(GuardianTransfer.channel, null));
    await tester.pumpWidget(MaterialApp(
        localizationsDelegates: localizationDelegates,
        supportedLocales: S.delegate.supportedLocales,
        locale: const Locale('en'),
        home: GuardianCustodyPage(scan: (_) async => null)));
    await tester.pumpAndSettle();
    final header = find.text('In Progress (5)');
    final saved = find.widgetWithText(ListTile, 'Alice');
    final logo = find.byWidgetPredicate((w) => w is Image && w.semanticLabel == 'Cake Wallet');
    expect(header.hitTestable(), findsOneWidget);
    expect(find.text('Continue Guardian setup'), findsNothing);
    expect(find.text('Expired setup'), findsNothing);
    expect(find.descendant(of: saved, matching: logo).hitTestable(), findsOneWidget);
    await tester.tap(header);
    await tester.pumpAndSettle();
    expect(find.text('Continue Guardian setup'), findsNWidgets(4));
    expect(find.text('Expired setup'), findsOneWidget);
    await tester.tap(header);
    await tester.pumpAndSettle();
    expect(find.text('Continue Guardian setup'), findsNothing);
    await tester.tap(find.text('Alice'));
    await tester.pumpAndSettle();
    expect(find.text('Guardian details'), findsOneWidget);
    expect(logo, findsOneWidget);
  });

  testWidgets('saved Guardian opens details and scans only on explicit recovery action',
      (tester) async {
    var scans = 0;
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(GuardianTransfer.channel, (call) async {
      if (call.method == 'importDates') return <String, int>{};
      if (call.method == 'pending') return [];
      expect(call.method, 'list');
      return {'00000000000000000000000000000001': 'Alice'};
    });
    addTearDown(() => messenger.setMockMethodCallHandler(GuardianTransfer.channel, null));
    await tester.pumpWidget(MaterialApp(
        localizationsDelegates: localizationDelegates,
        supportedLocales: S.delegate.supportedLocales,
        locale: const Locale('en'),
        home: GuardianCustodyPage(scan: (_) async {
      scans++;
      return null;
    })));
    await tester.pumpAndSettle();
    expect(find.text('Saved Guardians'), findsOneWidget);
    await tester.tap(find.text('Alice'));
    await tester.pumpAndSettle();
    expect(find.text('Guardian details'), findsOneWidget);
    expect(find.text('Show custody receipt'), findsOneWidget);
    expect(scans, 0);
    await tester.tap(find.text('Return to owner'));
    await tester.pumpAndSettle();
    expect(find.text('Get a recovery request from the owner'), findsOneWidget);
    expect(scans, 0);
    await tester.tap(find.text('Scan recovery request'));
    await tester.pumpAndSettle();
    expect(scans, 1);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.text('Guardian details'), findsOneWidget);
  });

  testWidgets(
      'wizard leads from the invitation to the reply and from encrypted delivery to the receipt',
      (tester) async {
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(GuardianTransfer.channel, (call) async {
      if (call.method == 'qr')
        return base64Decode(
            'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+a3ioAAAAASUVORK5CYII=');
      if (call.method == 'fingerprint') return '0123456789abcdef' * 4;
      expect(call.method, 'copy');
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(GuardianTransfer.channel, null));
    var step = CupcakeStep.invite;
    await tester.pumpWidget(MaterialApp(
        localizationsDelegates: localizationDelegates,
        supportedLocales: S.delegate.supportedLocales,
        locale: const Locale('en'),

        home: Scaffold(
            body: StatefulBuilder(
                builder: (_, setState) => CupcakeCustodyWizard(
                      name: 'Alice',
                      step: step,
                      packet: step == CupcakeStep.invite ? offerPacket : depositPacket,
                      busy: false,
                      error: null,
                      canShowAgain: true,
                      onRestart: () {},
                      onClose: () {},
                      onShowAgain: () {},
                      onShared: () => setState(() => step =
                          step == CupcakeStep.invite ? CupcakeStep.reply : CupcakeStep.receipt),
                      onInput: (source) {
                        expect(source, 'paste');
                        setState(() => step =
                            step == CupcakeStep.reply ? CupcakeStep.deliver : CupcakeStep.complete);
                      },
                    )))));
    await tester.pumpAndSettle();
    Future<void> tap(String label) async {
      final item = find.text(label);
      await Scrollable.ensureVisible(tester.element(item), alignment: 0.5);
      await tester.pumpAndSettle();
      expect(item.hitTestable(), findsOneWidget);
      await tester.tap(item);
      await tester.pumpAndSettle();
    }

    await tap('Copy link');
    expect(find.text('Continue').hitTestable(), findsOneWidget);
    await tap('Continue');
    expect(find.text('Wait for the Cupcake reply'), findsOneWidget);
    await tap('Paste reply');
    expect(find.text('Share the encrypted Guardian'), findsOneWidget);
    await tap('Copy link');
    expect(find.text('Continue').hitTestable(), findsOneWidget);
    await tap('Continue');
    expect(find.text('Wait for the custody receipt'), findsOneWidget);
    await tap('Paste receipt');
    expect(find.text('Custody confirmed'), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  testWidgets(
      'external handoff saves the waiting step before opening Cupcake and restores it on failure',
      (tester) async {
    final calls = <String>[];
    var installed = false;
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(GuardianTransfer.channel, (call) async {
      if (call.method == 'qr')
        return base64Decode(
            'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+a3ioAAAAASUVORK5CYII=');
      if (call.method == 'fingerprint') return '0123456789abcdef' * 4;
      expect(call.method, 'openLink');
      calls.add('open');
      return installed;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(GuardianTransfer.channel, null));
    await tester.pumpWidget(MaterialApp(
        localizationsDelegates: localizationDelegates,
        supportedLocales: S.delegate.supportedLocales,
        locale: const Locale('en'),

        home: Scaffold(
            body: ListView(children: [
      GuardianMessagePanel(
        text: offerPacket,
        label: 'Invitation',
        onHandoff: (waiting) async {
          calls.add(waiting ? 'save wait' : 'restore');
        },
        onShared: () => calls.add('next'),
      ),
    ]))));
    await tester.pumpAndSettle();
    final button = find.text('Open in Cupcake');
    await tester.ensureVisible(button);
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(calls, ['save wait', 'open', 'restore']);
    installed = true;
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(calls, ['save wait', 'open', 'restore', 'save wait', 'open', 'next']);
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  testWidgets('reopening or dismissing a pending request preserves its receiving key',
      (tester) async {
    const pending = 'existing request';
    const fresh = 'new request';
    final fingerprint = '0123456789abcdef' * 4;
    final images = <String>[];
    var created = 0;
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(GuardianTransfer.channel, (call) async {
      switch (call.method) {
        case 'pending':
          expect(call.arguments, {'purpose': 'recovery'});
          return [
            <String, String>{'id': fingerprint, 'text': pending}
          ];
        case 'request':
          created++;
          return fresh;
        case 'qr':
          images.add(call.arguments['text'] as String);
          return base64Decode(
              'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+a3ioAAAAASUVORK5CYII=');
        case 'fingerprint':
          return fingerprint;
        default:
          fail('Unexpected platform operation');
      }
    });
    addTearDown(() => messenger.setMockMethodCallHandler(GuardianTransfer.channel, null));
    await tester.pumpWidget(MaterialApp(
        localizationsDelegates: localizationDelegates,
        supportedLocales: S.delegate.supportedLocales,
        locale: const Locale('en'),
        home: Builder(builder: (context) {
      return Scaffold(
          body: TextButton(
        onPressed: () => GuardianTransfer.requestRecovery(context),
        child: const Text('Request'),
      ));
    })));
    Future<void> choose(String label) async {
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
    }

    await choose('Request');
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    expect(created, 0);
    expect(images, isEmpty);

    await choose('Request');
    await choose('Show pending QR again');
    expect(created, 0);
    expect(images, [pending]);

    await choose('Done');
    await choose('Request');
    await choose('Request another Guardian');
    expect(created, 1);
    expect(images, [pending, fresh]);
    await choose('Done');
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
}
