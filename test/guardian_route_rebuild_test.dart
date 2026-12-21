import 'package:cake_wallet/di.dart';
import 'package:cake_wallet/generated/i18n.dart';
import 'package:cake_wallet/locales/locale.dart';
import 'package:cake_wallet/router.dart';
import 'package:cake_wallet/routes.dart';
import 'package:cake_wallet/src/screens/guardian_recovery/guardian_recovery_page.dart';
import 'package:cake_wallet/store/settings_store.dart';
import 'package:cake_wallet/themes/core/theme_store.dart';
import 'package:cake_wallet/themes/utils/theme_list.dart';
import 'package:cake_wallet/view_model/guardian_backup_view_model.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

class _Settings extends Mock implements SettingsStore {}

class _Themes extends Mock implements ThemeStore {}

/// A route builds its page again whenever its navigator is rebuilt. Inside a
/// ModalNavigator that happens each time a dialog opens on the root navigator
/// (the export passphrase dialog, for example). The Guardians routes must keep
/// one page and one view model per opening, or an export waiting on that
/// dialog finds its screen disposed and silently does nothing.
void main() {
  setUpAll(() {
    // BasePage reads the background image from the settings store.
    final settings = _Settings();
    when(() => settings.backgroundImage).thenReturn('');
    if (!getIt.isRegistered<SettingsStore>()) getIt.registerSingleton<SettingsStore>(settings);
    final themes = _Themes();
    when(() => themes.currentTheme).thenReturn(ThemeList.lightTheme);
    if (!getIt.isRegistered<ThemeStore>()) getIt.registerSingleton<ThemeStore>(themes);
  });

  for (final route in [Routes.guardianBackup, Routes.guardianRestore]) {
    testWidgets('$route keeps its page and view model while its navigator rebuilds',
        (tester) async {
      final created = <GuardianBackupViewModel>[];
      if (getIt.isRegistered<GuardianRecoveryPage>()) getIt.unregister<GuardianRecoveryPage>();
      getIt.registerFactoryParam<GuardianRecoveryPage, bool, void>((_, __) {
        final viewModel = GuardianBackupViewModel();
        created.add(viewModel);
        return GuardianRecoveryPage(viewModel);
      });
      addTearDown(() => getIt.unregister<GuardianRecoveryPage>());

      late StateSetter rebuildNavigator;
      final navigatorKey = GlobalKey<NavigatorState>();
      await tester.pumpWidget(MaterialApp(
        localizationsDelegates: localizationDelegates,
        supportedLocales: S.delegate.supportedLocales,
        locale: const Locale('en'),
        home: StatefulBuilder(builder: (context, setState) {
          rebuildNavigator = setState;
          // A new Navigator widget on every build, as ModalNavigator produces
          // when its sheet is rebuilt.
          return Navigator(
            key: navigatorKey,
            onGenerateRoute: (_) => createRoute(RouteSettings(name: route)),
          );
        }),
      ));
      await tester.pump();
      final page = tester.widget(find.byType(GuardianRecoveryPage));
      expect(created, hasLength(1));

      for (var i = 0; i < 3; i++) {
        rebuildNavigator(() {});
        await tester.pump();
      }
      expect(created, hasLength(1));
      expect(identical(tester.widget(find.byType(GuardianRecoveryPage)), page), isTrue);
    });
  }
}
