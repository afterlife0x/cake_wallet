import 'dart:async';
import 'package:cake_wallet/core/auth_service.dart';
import 'package:cake_wallet/core/node_switching_service.dart';
import 'package:cake_wallet/core/trade_monitor.dart';
import 'package:cake_wallet/routes.dart';
import 'package:cake_wallet/src/screens/root/root.dart';
import 'package:cake_wallet/store/app_store.dart';
import 'package:cake_wallet/store/authentication_store.dart';
import 'package:cake_wallet/view_model/link_view_model.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:trezor_connect/trezor_connect.dart';

class _Auth extends Mock implements AuthService {}

class _App extends Mock implements AppStore {}

class _Authentication extends Mock implements AuthenticationStore {}

class _Trade extends Mock implements TradeMonitor {}

class _Nodes extends Mock implements NodeSwitchingService {}

class _Link extends Mock implements LinkViewModel {}

class _Trezor extends Mock implements TrezorConnect {}

class _Observer extends NavigatorObserver {
  final names = <String?>[];
  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    names.add(route.settings.name);
  }
}

void main() {
  testWidgets('a removed Root stops listening for lifecycle changes', (tester) async {
    final auth = _Auth();
    final authentication = _Authentication();
    when(() => auth.requireAuth()).thenAnswer((_) async => false);
    when(() => authentication.state).thenReturn(AuthenticationState.allowed);
    final root = await _pumpRoot(tester, auth: auth, authentication: authentication);
    final done = expectLater(root.currentState!.isInactive, emitsDone);
    await tester.pumpWidget(const SizedBox.shrink());
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    await done;
    expect(tester.takeException(), isNull);
  });

  testWidgets('resume queues unlock without waiting for Root to draw', (tester) async {
    final auth = _Auth();
    final app = _App();
    final authentication = _Authentication();
    final trade = _Trade();
    final nodes = _Nodes();
    final observer = _Observer();
    final navigator = GlobalKey<NavigatorState>();
    final root = GlobalKey<RootState>();
    when(() => auth.requireAuth()).thenAnswer((_) async => false);
    when(() => authentication.state).thenReturn(AuthenticationState.allowed);
    when(() => app.wallet).thenReturn(null);
    when(() => nodes.performHealthCheck()).thenAnswer((_) async {});
    await tester.pumpWidget(MaterialApp(
      navigatorKey: navigator,
      navigatorObservers: [observer],
      onGenerateRoute: (settings) => MaterialPageRoute<void>(
          settings: settings, builder: (_) => const Scaffold(body: Text('locked'))),
      home: Root(
          key: root,
          authenticationStore: authentication,
          appStore: app,
          navigatorKey: navigator,
          authService: auth,
          linkViewModel: _Link(),
          tradeMonitor: trade,
          nodeSwitchingService: nodes,
          trezorConnect: _Trezor(),
          quickActionsStream: const Stream.empty(),
          child: const Scaffold()),
    ));
    await tester.pump();
    root.currentState!.didChangeAppLifecycleState(AppLifecycleState.paused);
    when(() => auth.requireAuth()).thenAnswer((_) async => true);
    root.currentState!.didChangeAppLifecycleState(AppLifecycleState.resumed);
    // Flush the auth future without pumping a rendering frame.
    await tester.runAsync(() async => Future<void>.delayed(Duration.zero));
    expect(observer.names.where((name) => name == Routes.unlock).length, 1);
    when(() => auth.requireAuth()).thenAnswer((_) async => false);
    root.currentState!.didChangeAppLifecycleState(AppLifecycleState.resumed);
    await tester.runAsync(() async => Future<void>.delayed(Duration.zero));
    expect(observer.names.where((name) => name == Routes.unlock).length, 1);
    await tester.pumpAndSettle();
  });

  testWidgets('Root lays out above MaterialApp, without an ambient Directionality', (tester) async {
    final auth = _Auth();
    final app = _App();
    final authentication = _Authentication();
    final nodes = _Nodes();
    when(() => auth.requireAuth()).thenAnswer((_) async => false);
    when(() => authentication.state).thenReturn(AuthenticationState.allowed);
    when(() => app.wallet).thenReturn(null);
    when(() => nodes.performHealthCheck()).thenAnswer((_) async {});
    // Same nesting as the app: Root wraps the MaterialApp.
    await tester.pumpWidget(Root(
        key: GlobalKey<RootState>(),
        authenticationStore: authentication,
        appStore: app,
        navigatorKey: GlobalKey<NavigatorState>(),
        authService: auth,
        linkViewModel: _Link(),
        tradeMonitor: _Trade(),
        nodeSwitchingService: nodes,
        trezorConnect: _Trezor(),
        quickActionsStream: const Stream.empty(),
        child: const MaterialApp(home: Scaffold(body: Text('wallet')))));
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(find.text('wallet'), findsOneWidget);
  });

  testWidgets('the cover comes off once the unlock page is in place', (tester) async {
    final auth = _Auth();
    final authentication = _Authentication();
    when(() => auth.requireAuth()).thenAnswer((_) async => false);
    when(() => authentication.state).thenReturn(AuthenticationState.allowed);
    final root = await _pumpRoot(tester, auth: auth, authentication: authentication);

    root.currentState!.didChangeAppLifecycleState(AppLifecycleState.paused);
    await tester.pump();
    expect(_cover, findsOneWidget);
    when(() => auth.requireAuth()).thenAnswer((_) async => true);
    root.currentState!.didChangeAppLifecycleState(AppLifecycleState.resumed);
    await tester.runAsync(() async => Future<void>.delayed(Duration.zero));
    // While the unlock page slides in, the wallet stays covered.
    await tester.pump();
    expect(_cover, findsOneWidget);
    // Once it is in place, the user sees it, not a black screen.
    await tester.pumpAndSettle();
    expect(_cover, findsNothing);
    expect(find.text('locked'), findsOneWidget);
  });

  testWidgets('resuming before the first unlock leaves no cover', (tester) async {
    final auth = _Auth();
    final authentication = _Authentication();
    final observer = _Observer();
    when(() => auth.requireAuth()).thenAnswer((_) async => true);
    // The login page is up: no wallet is open yet.
    when(() => authentication.state).thenReturn(AuthenticationState.installed);
    final root =
        await _pumpRoot(tester, auth: auth, authentication: authentication, observer: observer);

    root.currentState!.didChangeAppLifecycleState(AppLifecycleState.paused);
    root.currentState!.didChangeAppLifecycleState(AppLifecycleState.resumed);
    await tester.runAsync(() async => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();
    expect(_cover, findsNothing);
    expect(observer.names, isNot(contains(Routes.unlock)));
  });

  testWidgets('a link opened while an unlock is pending waits for the PIN', (tester) async {
    final auth = _Auth();
    final authentication = _Authentication();
    final link = _Link();
    when(() => link.handleLink()).thenAnswer((_) async {});
    when(() => auth.requireAuth()).thenAnswer((_) async => true);
    // A wallet created in this session: links skip the PIN while it is open.
    when(() => authentication.state).thenReturn(AuthenticationState.allowedCreate);
    final root = await _pumpRoot(tester, auth: auth, authentication: authentication, link: link);
    final market = Uri.parse('cakewallet://market?asset=XMR');

    root.currentState!.handleDeepLinking(market);
    await tester.runAsync(() async => Future<void>.delayed(Duration.zero));
    verify(() => link.handleLink()).called(1);

    // Back from the background: the unlock is pending, so the link waits.
    root.currentState!.didChangeAppLifecycleState(AppLifecycleState.paused);
    root.currentState!.didChangeAppLifecycleState(AppLifecycleState.resumed);
    await tester.runAsync(() async => Future<void>.delayed(Duration.zero));
    root.currentState!.handleDeepLinking(Uri.parse('cakewallet://market?asset=BTC'));
    await tester.runAsync(() async => Future<void>.delayed(Duration.zero));
    verifyNever(() => link.handleLink());
    await tester.pumpAndSettle();
  });
}

/// The black cover Root puts over the app while it is locked.
final _cover = find.byWidgetPredicate((w) => w is ColoredBox && w.color == Colors.black);

/// Root around a MaterialApp, as in the app, so the cover sits above every
/// page; every route the app opens shows "locked".
Future<GlobalKey<RootState>> _pumpRoot(WidgetTester tester,
    {required AuthService auth,
    required AuthenticationStore authentication,
    LinkViewModel? link,
    _Observer? observer}) async {
  final app = _App();
  final nodes = _Nodes();
  final trezor = _Trezor();
  final navigator = GlobalKey<NavigatorState>();
  final root = GlobalKey<RootState>();
  when(() => app.wallet).thenReturn(null);
  when(() => nodes.performHealthCheck()).thenAnswer((_) async {});
  when(() => trezor.callbackBackUri).thenReturn('cakewallet-trezor://callback');
  await tester.pumpWidget(Root(
    key: root,
    authenticationStore: authentication,
    appStore: app,
    navigatorKey: navigator,
    authService: auth,
    linkViewModel: link ?? _Link(),
    tradeMonitor: _Trade(),
    nodeSwitchingService: nodes,
    trezorConnect: trezor,
    quickActionsStream: const Stream.empty(),
    child: MaterialApp(
      navigatorKey: navigator,
      navigatorObservers: [if (observer != null) observer],
      onGenerateRoute: (settings) => MaterialPageRoute<void>(
          settings: settings, builder: (_) => const Scaffold(body: Text('locked'))),
      home: const Scaffold(body: Text('wallet')),
    ),
  ));
  await tester.pump();
  return root;
}
