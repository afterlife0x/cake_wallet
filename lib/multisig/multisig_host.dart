import "dart:async";
import "dart:io";

import "package:cake_multisig/multisig_app.dart";
import "package:cake_wallet/core/auth_service.dart";
import "package:cake_wallet/core/totp_request_details.dart";
import "package:cake_wallet/di.dart";
import "package:cake_wallet/entities/preferences_key.dart";
import "package:cake_wallet/generated/i18n.dart";
import "package:cake_wallet/main.dart" show navigatorKey;
import "package:cake_wallet/routes.dart";
import "package:cake_wallet/src/screens/auth/auth_page.dart";
import "package:cake_wallet/store/settings_store.dart";
import "package:cw_core/utils/print_verbose.dart";
import "package:cw_core/utils/proxy_wrapper.dart";
import "package:cw_core/wallet_type.dart";
import "package:flutter/widgets.dart";
import "package:guardian_transfer/guardian_transfer.dart" show cakeWalletNearbyBrand;
import "package:path_provider/path_provider.dart";
import "package:shared_preferences/shared_preferences.dart";
import "package:socks5_proxy/socks_client.dart";

/// How Cake Wallet hosts the multisig groups (iOS): the store on the app's
/// support directory, the Monero node from Settings, Monero Settings, Nodes,
/// reached the way the app reaches it (built-in Tor, or the node's SOCKS
/// proxy), Cake's own payment confirmation before a signature, and the
/// duress wipe.

Future<MultisigStore>? _store;

/// The app's one multisig store. One for the app: it holds the open groups
/// and the key that opens them, as the app holds its open wallet.
Future<MultisigStore> cakeMultisigStore() => _store ??= getApplicationSupportDirectory().then(
      (directory) => MultisigStore(
        directory,
        host: _CakeMultisigHost.host,
        authorize: _CakeMultisigHost.authorizePayment,
        nearbyBrand: cakeWalletNearbyBrand,
      ),
    );

/// Whether the main screen shows a multisig group instead of the wallet, and
/// which one. The main screen and the wallet list share it: the groups are
/// listed with the wallets, and the one chosen there is shown in front, as a
/// chosen wallet is.
class CakeMultisigMode extends ChangeNotifier {
  CakeMultisigMode._();

  static final instance = CakeMultisigMode._();

  bool _active = false;
  MultisigDashboard? _dashboard;
  Future<MultisigDashboard>? _opening;

  /// The main screen shows the selected group.
  bool get active => _active;

  /// The groups, once [groups], [enter] or [show] first ran.
  MultisigDashboard? get dashboard => _dashboard;

  /// Bumped when the wallet list chose what the main screen shows, so that
  /// the dashboard goes back to it.
  final homeRequests = ValueNotifier<int>(0);

  Future<MultisigDashboard> _ensure() => _opening ??= () async {
        final store = await cakeMultisigStore();
        final preferences = await SharedPreferences.getInstance();
        final dashboard = _dashboard = MultisigDashboard(store);
        // The selected group is remembered, as the current wallet is.
        final remembered = preferences.getString(PreferencesKey.multisigSelectedGroup);
        if (remembered != null) {
          dashboard.select(remembered);
        }
        var saved = remembered;
        dashboard.addListener(() {
          final id = dashboard.selected?.id;
          if (id != null && id != saved) {
            saved = id;
            unawaited(preferences.setString(PreferencesKey.multisigSelectedGroup, id));
          }
        });
        notifyListeners();
        return dashboard;
      }();

  /// Reads the list of groups (names and settings only: nothing is opened).
  Future<void> groups() async => (await _ensure()).load();

  /// Shows the groups on the main screen, the selected one in front.
  Future<void> enter() async {
    if (!_active) {
      _active = true;
      notifyListeners();
    }
    final dashboard = await _ensure();
    await dashboard.load();
    if (!_active) {
      return;
    }
    // Kept synced in the background while shown, like the wallets.
    dashboard.startAutoSync();
    // Opens any group not open yet; groups already open stay as they are.
    if (dashboard.groups.isNotEmpty) {
      await dashboard.unlock();
    }
  }

  /// Shows the wallet on the main screen again.
  void leave() {
    _dashboard?.stopAutoSync();
    if (_active) {
      _active = false;
      notifyListeners();
    }
  }

  /// Chosen in the wallet list: [groupId] in front of the main screen.
  Future<void> show(String groupId) async {
    (await _ensure()).select(groupId);
    homeRequests.value++;
    await enter();
  }

  /// Chosen in the wallet list: the current wallet on the main screen.
  void showWallet() {
    leave();
    homeRequests.value++;
  }

  Future<void> _reset() async {
    leave();
    _dashboard?.dispose();
    _dashboard = null;
    _opening = null;
    notifyListeners();
    await (await SharedPreferences.getInstance()).remove(PreferencesKey.multisigSelectedGroup);
  }
}

/// Removes everything multisig keeps on this device: the open groups, the
/// Secure Enclave key and every group record. Part of the duress PIN's wipe.
Future<void> wipeCakeMultisig() async {
  try {
    await CakeMultisigMode.instance._reset();
  } catch (_) {
    printV("[DURESS] Multisig selection reset failed");
  }
  final store = _store;
  _store = null;
  if (store != null) {
    try {
      (await store).lock();
    } catch (_) {
      printV("[DURESS] Multisig store lock failed");
    }
  }
  try {
    await MultisigKeystore.wipe();
  } catch (_) {
    printV("[DURESS] Multisig key wipe failed");
  }
  try {
    final directory = Directory("${(await getApplicationSupportDirectory()).path}/cake_multisig");
    if (directory.existsSync()) {
      directory.deleteSync(recursive: true);
    }
  } catch (_) {
    printV("[DURESS] Multisig records wipe failed");
  }
}

abstract final class _CakeMultisigHost {
  static const host = MultisigHost(
    network: Network.mainnet,
    node: _moneroNode,
    checkDirectConnection: _checkConnection,
    transport: _testNodeTransport,
  );

  /// The confirmation Cake asks before any payment: the PIN or biometrics
  /// unless they were just entered, then 2FA when it is set for sends. A
  /// wrong PIN lets the user try again; closing the page declines.
  static Future<bool> authorizePayment(BuildContext context) async {
    final settings = getIt.get<SettingsStore>();
    final require2fa = settings.shouldRequireTOTP2FAForSendsToNonContact;
    if (!require2fa && !await getIt.get<AuthService>().requireAuth()) {
      return true;
    }

    final navigator = navigatorKey.currentState;
    if (navigator == null || !navigator.mounted) {
      return false;
    }
    final result = Completer<bool>();
    void finish(bool authorized) {
      if (!result.isCompleted) {
        result.complete(authorized);
      }
    }

    var continuedTo2fa = false;
    unawaited(
      navigator.pushNamed<void>(
        Routes.auth,
        arguments: (bool authenticated, AuthPageState page) {
          if (!authenticated) {
            return;
          }
          if (settings.useTOTP2FA && require2fa) {
            continuedTo2fa = true;
            page.close(
              route: Routes.totpAuthCodePage,
              arguments: TotpAuthArgumentsModel(
                isForSetup: false,
                onTotpAuthenticationFinished: (verified, totp) {
                  if (verified) {
                    totp.close().then((_) => finish(true));
                  }
                },
              ),
            );
          } else {
            page.close().then((_) => finish(true));
          }
        },
      ).then((_) {
        // The PIN page went away without a confirmation.
        if (!continuedTo2fa) {
          finish(false);
        }
      }),
    );
    return result.future;
  }

  /// Whether the user chose built-in Tor: then every node request goes
  /// through it, and none is made until it runs.
  static bool _torChosen() =>
      getIt.get<SettingsStore>().currentBuiltinTor || (CakeTor.instance?.started ?? false);

  /// Refuses to connect while Tor is chosen but not running yet: a direct
  /// request would show the user's IP address to the node.
  static Future<void> _checkConnection() async {
    if (!_torChosen()) {
      return;
    }
    final tor = CakeTor.instance;
    if (tor == null || !tor.started || !tor.bootstrapped || tor.port <= 0) {
      throw MultisigNodeUnavailable(S.current.multisig_tor_starting);
    }
  }

  /// An HTTP client that connects through the SOCKS proxy at [host]:[port].
  static HttpClient Function() _throughSocks(InternetAddress host, int port) => () {
        final client = HttpClient();
        SocksTCPClient.assignToHttpClient(client, [ProxySettings(host, port)]);
        return client;
      };

  /// How every node is reached: through Tor when the user chose it, else
  /// directly (null).
  static Future<HttpClient Function()?> _testNodeTransport() async {
    await _checkConnection();
    return _torChosen()
        ? _throughSocks(InternetAddress.loopbackIPv4, CakeTor.instance!.port)
        : null;
  }

  /// The current Monero node, reached as the app reaches it: through Tor
  /// when the user chose it, else through the node's own SOCKS proxy when it
  /// has one, else directly. A `.onion` node needs Tor.
  static Future<MultisigNode> _moneroNode() async {
    await _checkConnection();
    final settings = getIt.get<SettingsStore>();
    final node = settings.getCurrentNode(WalletType.monero);
    final address = node.uriRaw.trim();
    final uri = Uri.tryParse("${node.isSSL ? "https" : "http"}://$address/");
    if (address.isEmpty || uri == null || uri.host.isEmpty) {
      throw MultisigNodeUnavailable(S.current.multisig_choose_node);
    }
    HttpClient Function()? client;
    if (_torChosen()) {
      client = _throughSocks(InternetAddress.loopbackIPv4, CakeTor.instance!.port);
    } else if (uri.host.endsWith(".onion")) {
      throw MultisigNodeUnavailable(S.current.multisig_onion_needs_tor);
    } else {
      final proxy = node.socksProxyAddress?.trim() ?? "";
      if (proxy.isNotEmpty) {
        final parsed = Uri.tryParse("socks5://$proxy");
        final host = parsed == null ? null : InternetAddress.tryParse(parsed.host);
        if (parsed == null || host == null || !parsed.hasPort) {
          throw MultisigNodeUnavailable(S.current.multisig_choose_node);
        }
        client = _throughSocks(host, parsed.port);
      }
    }
    final login = node.login;
    return MultisigNode(
      uri,
      login: login == null || login.isEmpty
          ? null
          : NodeLogin(username: login, password: node.password ?? ""),
      httpClient: client,
    );
  }
}
