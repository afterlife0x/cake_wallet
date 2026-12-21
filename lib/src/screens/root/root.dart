import 'dart:async';
import 'dart:io';
import 'package:url_launcher/url_launcher.dart';

import 'package:cake_wallet/bitcoin/bitcoin.dart';
import 'package:cake_wallet/core/auth_service.dart';
import 'package:cake_wallet/core/node_switching_service.dart';
import 'package:cake_wallet/core/totp_request_details.dart';
import 'package:cake_wallet/core/trade_monitor.dart';
import 'package:cake_wallet/entities/qr_scanner.dart';
import 'package:cake_wallet/reactions/wallet_utils.dart';
import 'package:cake_wallet/routes.dart';
import 'package:cake_wallet/src/screens/auth/auth_page.dart';
import 'package:cake_wallet/src/screens/setup_2fa/setup_2fa_enter_code_page.dart';
import 'package:cake_wallet/store/app_store.dart';
import 'package:cake_wallet/store/authentication_store.dart';
import 'package:cake_wallet/utils/device_info.dart';
import 'package:cake_wallet/view_model/link_view_model.dart';
import 'package:cw_core/utils/print_verbose.dart';
import 'package:cw_core/utils/socket_health_logger.dart';
import 'package:cw_core/wallet_base.dart';
import 'package:cw_core/wallet_type.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mobx/mobx.dart';
import 'package:trezor_connect/trezor_connect.dart';
import 'package:uni_links/uni_links.dart';

class Root extends StatefulWidget {
  Root({
    required Key key,
    required this.authenticationStore,
    required this.appStore,
    required this.child,
    required this.navigatorKey,
    required this.authService,
    required this.linkViewModel,
    required this.tradeMonitor,
    required this.nodeSwitchingService,
    required this.trezorConnect,
    this.initialQuickAction,
    required this.quickActionsStream,
  }) : super(key: key);

  final AuthenticationStore authenticationStore;
  final AppStore appStore;
  final GlobalKey<NavigatorState> navigatorKey;
  final AuthService authService;
  final Widget child;
  final LinkViewModel linkViewModel;
  final TradeMonitor tradeMonitor;
  final NodeSwitchingService nodeSwitchingService;
  final TrezorConnect trezorConnect;
  final String? initialQuickAction;
  final Stream<Uri?> quickActionsStream;

  @override
  RootState createState() => RootState();
}

class RootState extends State<Root> with WidgetsBindingObserver {
  RootState()
      : _isInactiveController = StreamController<bool>.broadcast(),
        _isInactive = false,
        _requestAuth = true,
        _postFrameCallback = false;

  Stream<bool> get isInactive => _isInactiveController.stream;
  final StreamController<bool> _isInactiveController;
  bool _isInactive;
  bool _postFrameCallback;
  bool _requestAuth;
  bool _resumeAuthRequired = false;
  bool _obscureContent = false;

  static const _marketLinks = MethodChannel('com.cake_wallet/market_links');
  String? _lastMarketLink;
  DateTime? _lastMarketLinkAt;
  StreamSubscription<Uri?>? stream;
  StreamSubscription<Uri?>? _quickActions;
  ReactionDisposer? _walletReactionDisposer;
  ReactionDisposer? _deepLinksReactionDisposer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);

    widget.authService.requireAuth().then((value) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() => _requestAuth = value);
      });
    });
    if (DeviceInfo.instance.isMobile) {
      initUniLinks();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (Platform.isIOS) _marketLinks.setMethodCallHandler(null);
    unawaited(stream?.cancel());
    unawaited(_quickActions?.cancel());
    unawaited(_isInactiveController.close());
    _walletReactionDisposer?.call();
    _deepLinksReactionDisposer?.call();
    super.dispose();
  }

  /// handle app links while the app is already started
  /// whether its in the foreground or in the background.
  Future<void> initUniLinks() async {
    try {
      if (Platform.isIOS) {
        _marketLinks.setMethodCallHandler((call) async {
          if (call.method == 'ready') await _takeMarketLink();
        });
        await _takeMarketLink();
        if (!mounted) return;
      }
      stream = uriLinkStream.listen((Uri? uri) {
        handleDeepLinking(uri);
      });

      // listen for quick actions
      _quickActions = widget.quickActionsStream.listen((Uri? uri) {
        handleDeepLinking(uri);
      });

      handleDeepLinking(await getInitialUri());
      if (!mounted) return;

      if (widget.initialQuickAction != null) {
        final uri = Uri.parse('cakewallet://quickaction/${widget.initialQuickAction}');
        handleDeepLinking(uri);
      }
    } catch (e) {
      printV(e);
    }
  }

  Future<void> _takeMarketLink() async {
    try {
      final value = await _marketLinks.invokeMethod<String>('take');
      if (value != null && mounted) handleDeepLinking(Uri.tryParse(value));
    } on MissingPluginException catch (_) {
      // Other platforms and builds without the scene adapter use uni_links.
    } on PlatformException catch (_) {}
  }

  void handleDeepLinking(Uri? uri) async {
    if (uri == null || !mounted) return;
    if (uri.scheme == 'cakewallet' && uri.host == 'market') {
      final now = DateTime.now();
      if (_lastMarketLink == uri.toString() &&
          _lastMarketLinkAt != null &&
          now.difference(_lastMarketLinkAt!).inSeconds < 2) return;
      _lastMarketLink = uri.toString();
      _lastMarketLinkAt = now;
    }

    widget.linkViewModel.currentLink = uri;

    if (uri.toString().startsWith(widget.trezorConnect.callbackBackUri)) {
      widget.trezorConnect.handleCallback(uri);
      return;
    }

    bool requireAuth = await widget.authService.requireAuth();
    if (!mounted) return;

    // A wallet created in this session skips the PIN for links, but not while
    // an unlock on resume is pending: the unlock callback opens the link
    // (linkViewModel.getRouteToGo()) once the PIN is entered.
    final unlockPending = _isInactive || _postFrameCallback || _resumeAuthRequired;
    if (widget.authenticationStore.state == AuthenticationState.allowedCreate &&
        !unlockPending) {
      requireAuth = false;
    }

    if (!requireAuth &&
        (widget.authenticationStore.state == AuthenticationState.allowed ||
            widget.authenticationStore.state == AuthenticationState.allowedCreate)) {
      _navigateToDeepLinkScreen();
      return;
    }

    _deepLinksReactionDisposer?.call();
    _deepLinksReactionDisposer = reaction(
      (_) => widget.authenticationStore.state,
      (AuthenticationState state) {
        if (state == AuthenticationState.allowed || state == AuthenticationState.allowedCreate) {
          if (widget.appStore.wallet == null) {
            waitForWalletInstance(context);
          } else {
            _navigateToDeepLinkScreen();
          }
          _deepLinksReactionDisposer?.call();
          _deepLinksReactionDisposer = null;
        }
      },
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.paused:
        if (isQrScannerShown) {
          return;
        }

        if (!_isInactive &&
            (widget.authenticationStore.state == AuthenticationState.allowed ||
                widget.authenticationStore.state == AuthenticationState.allowedCreate)) {
          setState(() {
            _requestAuth = false;
            _obscureContent = true;
            _setInactive(true);
          });
        }

        if (widget.appStore.wallet?.type == WalletType.bitcoin) {
          bitcoin!.stopPayjoinSessions(widget.appStore.wallet!);
        }

        widget.tradeMonitor.stopTradeMonitoring();

        break;
      case AppLifecycleState.resumed:
        if (Platform.isIOS) unawaited(_takeMarketLink());
        // Only a wallet that was unlocked when the app left needs covering.
        // Before the first unlock there is nothing behind the login page, and
        // an unlock page that is already up covers the wallet by itself:
        // covering either would leave a black screen nothing ever removes.
        final cover = _isInactive && !_postFrameCallback;
        if (mounted && cover) {
          setState(() => _obscureContent = true);
        }
        widget.authService.requireAuth().then((value) async {
          if (!cover) return;
          if (value) _resumeAuthRequired = true;
          if (mounted && value && Platform.isIOS) {
            try {
              await closeInAppWebView();
            } catch (_) {
              printV('Could not dismiss the in-app browser before authentication.');
            }
          }
          if (mounted) {
            setState(() {
              _requestAuth = _resumeAuthRequired;
              if (!_requestAuth &&
                  WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
                _obscureContent = false;
                _setInactive(false);
              }
            });
            if (_resumeAuthRequired) _showUnlock();
          }
        });
        if (widget.appStore.wallet?.type == WalletType.bitcoin &&
            widget.appStore.settingsStore.usePayjoin) {
          bitcoin!.resumePayjoinSessions(widget.appStore.wallet!);
        }

        widget.tradeMonitor.resumeTradeMonitoring();

        // Trigger node health check when app resumes
        widget.nodeSwitchingService.performHealthCheck();

        // Electrum Wallet socket health check and reconnection flow
        final wallet = widget.appStore.wallet;
        if (wallet != null && isElectrumWallet(wallet.type)) {
          SocketHealthLogger().logHealthCheck(
            walletType: wallet.type,
            walletName: wallet.name,
            syncStatus: wallet.syncStatus.toString(),
            wasReconnected: false,
            trigger: 'app_resume',
          );

          wallet.checkSocketHealth().then((isHealthy) {
            SocketHealthLogger().logHealthCheck(
              walletType: wallet.type,
              walletName: wallet.name,
              isHealthy: isHealthy,
              syncStatus: wallet.syncStatus.toString(),
              wasReconnected: true,
              trigger: 'app_resume_socket_health_check',
            );
          });
        }

        break;
      default:
        break;
    }
  }

  @override
  void didChangePlatformBrightness() {
    // Only handle theme changes when the app is active (not in background)
    if (_isInactive) return;

    if (widget.appStore.themeStore.themeMode == ThemeMode.system) {
      Future.delayed(Duration(milliseconds: Platform.isIOS ? 500 : 0), () {
        // Double-check that app is still active before applying theme change
        if (!mounted || _isInactive) return;

        final systemTheme = widget.appStore.themeStore.getThemeFromSystem();
        if (widget.appStore.themeStore.currentTheme != systemTheme) {
          widget.appStore.themeStore.setTheme(systemTheme);
        }
      });
    }
  }

  void _showUnlock() {
    if (!mounted) return;
    // this only happens when the app has been in the background for some time
    // this does NOT trigger when the app is started from the "closed" state!
    if (_isInactive && !_postFrameCallback && _requestAuth) {
      final navigator = widget.navigatorKey.currentState;
      if (!mounted || navigator == null) return;
      _postFrameCallback = true;
      // Built by the navigator's own route factory, as pushNamed would build
      // it, so that the cover can stay until this route is in place.
      final route = navigator.widget.onGenerateRoute!(RouteSettings(
        name: Routes.unlock,
        arguments: (bool isAuthenticatedSuccessfully, AuthPageState auth) {
          if (!isAuthenticatedSuccessfully) {
            return;
          }
          final useTotp = widget.appStore.settingsStore.useTOTP2FA;
          final shouldUseTotp2FAToAccessWallets =
              widget.appStore.settingsStore.shouldRequireTOTP2FAForAccessingWallet;
          if (useTotp && shouldUseTotp2FAToAccessWallets) {
            _reset();
            auth.close(
              route: Routes.totpAuthCodePage,
              arguments: TotpAuthArgumentsModel(
                onTotpAuthenticationFinished:
                    (bool isAuthenticatedSuccessfully, TotpAuthCodePageState totpAuth) {
                  if (!isAuthenticatedSuccessfully) {
                    return;
                  }
                  _reset();
                  totpAuth.close(
                    route: widget.linkViewModel.getRouteToGo(),
                    arguments: widget.linkViewModel.getRouteArgs(),
                  );
                  widget.linkViewModel.currentLink = null;
                },
                isForSetup: false,
                isClosable: false,
              ),
            );
          } else {
            _reset();
            auth.close(
              route: widget.linkViewModel.getRouteToGo(),
              arguments: widget.linkViewModel.getRouteArgs(),
            );
            widget.linkViewModel.currentLink = null;
          }
        },
      ))!;
      navigator.push(route);
      _uncoverOnceShown(route);
    }
  }

  /// The cover sits above the navigator, so it would hide the unlock page as
  /// well. It comes off only once the unlock page has finished sliding in:
  /// that page is opaque, so the wallet is never visible during the
  /// transition, and the user can see the page they must unlock with.
  void _uncoverOnceShown(Route<dynamic> route) {
    void uncover() {
      if (mounted && route.isActive && _obscureContent) {
        setState(() => _obscureContent = false);
      }
    }

    final animation = route is ModalRoute ? route.animation : null;
    if (animation == null || animation.isCompleted) {
      WidgetsBinding.instance.addPostFrameCallback((_) => uncover());
      return;
    }
    late final AnimationStatusListener listener;
    listener = (status) {
      if (status == AnimationStatus.completed) {
        animation.removeStatusListener(listener);
        uncover();
      }
    };
    animation.addStatusListener(listener);
  }

  @override
  Widget build(BuildContext context) {
    if (_isInactive && !_postFrameCallback && _requestAuth) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _showUnlock());
    }
    return WillPopScope(
      onWillPop: () async => false,
      // Root sits above MaterialApp, where no Directionality exists yet, so
      // the Stack must not use the default directional alignment.
      child: Stack(
        alignment: Alignment.topLeft,
        textDirection: TextDirection.ltr,
        children: [
          widget.child,
          if (_obscureContent) const Positioned.fill(child: ColoredBox(color: Colors.black)),
        ],
      ),
    );
  }

  void _reset() {
    setState(() {
      _resumeAuthRequired = false;
      _postFrameCallback = false;
      _obscureContent = false;
      _setInactive(false);
    });

    // Apply any missed theme changes after successful authentication
    if (widget.appStore.themeStore.themeMode == ThemeMode.system) {
      Future.delayed(Duration(milliseconds: 100), () {
        if (!mounted) return;
        final systemTheme = widget.appStore.themeStore.getThemeFromSystem();
        if (widget.appStore.themeStore.currentTheme != systemTheme) {
          widget.appStore.themeStore.setTheme(systemTheme);
        }
      });
    }
  }

  void _setInactive(bool value) {
    _isInactive = value;
    _isInactiveController.add(value);
  }

  void waitForWalletInstance(BuildContext context) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _walletReactionDisposer?.call();
        _walletReactionDisposer = reaction(
          (_) => widget.appStore.wallet,
          (WalletBase? wallet) {
            if (wallet != null) {
              _navigateToDeepLinkScreen();
              _walletReactionDisposer?.call();
              _walletReactionDisposer = null;
            }
          },
        );
      }
    });
  }

  void _navigateToDeepLinkScreen() {
    widget.linkViewModel.handleLink();
  }
}
