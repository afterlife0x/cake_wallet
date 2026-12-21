import "dart:async";
import "dart:convert";
import "dart:io";

import "package:cake_wallet/.secrets.g.dart" as secrets;
import "package:cake_wallet/core/fiat_conversion_service.dart";
import "package:cake_wallet/entities/fiat_api_mode.dart";
import "package:cake_wallet/new-ui/model/charts/charts_asset.dart";
import "package:cake_wallet/new-ui/model/charts/price_api_client.dart";
import "package:cake_wallet/new-ui/model/charts/price_data.dart";
import "package:cake_wallet/reactions/market_widget_batch.dart";
import "package:cake_wallet/store/settings_store.dart";
import "package:cw_core/crypto_currency.dart";
import "package:flutter/services.dart";
import "package:flutter/widgets.dart";
import "package:mobx/mobx.dart";

/// Share public quotes and the price service configuration with the extension.
/// The widget can refresh independently; it never reads wallet data or keys.
class MarketWidgetSync with WidgetsBindingObserver {
  MarketWidgetSync(this.settings);
  final SettingsStore settings;
  static const _channel = MethodChannel("com.cake_wallet/market_widgets");
  static MarketWidgetSync? _instance;
  int _generation = 0;
  bool _busy = false;

  static void start(SettingsStore settings) {
    if (!Platform.isIOS || _instance != null) {
      return;
    }
    final sync = _instance = MarketWidgetSync(settings);
    WidgetsBinding.instance.addObserver(sync);
    reaction(
      (_) => "${settings.fiatApiMode.raw}:${settings.fiatCurrency.title}",
      (_) {
        sync._generation++;
        // Send mode changes even while an old network request is outstanding.
        unawaited(sync._publish(null));
        if (settings.fiatApiMode != FiatApiMode.disabled) {
          unawaited(sync.refresh());
        }
      },
      fireImmediately: true,
    );
    Timer.periodic(const Duration(minutes: 5), (_) => sync.refresh());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(refresh());
    }
  }

  static void assetsChanged() {
    final sync = _instance;
    if (sync == null) {
      return;
    }
    sync._generation++;
    unawaited(sync.refresh());
  }

  Future<void> _publish(List<Map<String, dynamic>>? assets) async {
    final generation = _generation;
    final fiat = settings.fiatCurrency.title;
    final mode = settings.fiatApiMode;
    final config = {
      "fiat": fiat,
      "mode": mode == FiatApiMode.disabled
          ? "disabled"
          : mode == FiatApiMode.torOnly
              ? "torOnly"
              : "enabled",
    };
    try {
      await _channel.invokeMethod<void>(
        "configure",
        jsonEncode({...config, "apiKey": mode == FiatApiMode.enabled ? secrets.fiatApiKey : ""}),
      );
      if (assets == null ||
          generation != _generation ||
          fiat != settings.fiatCurrency.title ||
          mode != settings.fiatApiMode) {
        return;
      }
      await _channel.invokeMethod<void>(
        "publish",
        jsonEncode({"version": 1, ...config, "assets": mode == FiatApiMode.disabled ? [] : assets}),
      );
    } on PlatformException catch (_) {
      debugPrint("Market widgets: App Group cache unavailable. Check signing capabilities.");
    } on MissingPluginException catch (_) {
      debugPrint("Market widgets: native bridge unavailable.");
    }
  }

  Future<void> refresh() async {
    if (WidgetsBinding.instance.lifecycleState == AppLifecycleState.paused) {
      return;
    }
    if (settings.fiatApiMode == FiatApiMode.disabled) {
      // Retry the policy write after a transient App Group failure.
      await _publish(null);
      return;
    }
    if (_busy) {
      return;
    }
    _busy = true;
    final generation = _generation;
    final fiat = settings.fiatCurrency;
    final mode = settings.fiatApiMode;
    bool current() =>
        generation == _generation && mode == settings.fiatApiMode && fiat == settings.fiatCurrency;
    try {
      // Always offer the main coins, even before Charts has been opened.
      var chartAssets = <ChartsAsset>[];
      try {
        chartAssets = await ChartsAsset.get();
      } catch (_) {}
      if (!current()) {
        return;
      }
      chartAssets.sort((a, b) => (b.isFavorite ? 1 : 0).compareTo(a.isFavorite ? 1 : 0));
      final currencies = <CryptoCurrency>[
        CryptoCurrency.xmr,
        CryptoCurrency.btc,
        CryptoCurrency.eth,
        CryptoCurrency.ltc,
        CryptoCurrency.sol,
        CryptoCurrency.zec,
        ...chartAssets.map((item) => item.asset),
      ];
      final assets = {for (final asset in currencies) asset.apiString: asset}.values;

      // Let the shared store retain the complete previous quote, including
      // history and freshness, until a real result or failure arrives.
      await _publish(
        assets
            .take(50)
            .map(
              (asset) => <String, dynamic>{
                "id": asset.apiString,
                "symbol": asset.title,
                "price": null,
                "updatedAt": null,
                "failed": false,
              },
            )
            .toList(),
      );
      if (!current()) {
        return;
      }
      final rows = await marketWidgetBatch(
        assets.take(50).toList(),
        current: current,
        fetch: (asset) async {
          final id = asset.apiString;
          final value = await FiatConversionService.fetchPrice(
            crypto: asset,
            fiat: fiat,
            torOnly: mode == FiatApiMode.torOnly,
          ).timeout(const Duration(seconds: 25), onTimeout: () => 0);
          final valid = value.isFinite && value > 0;
          final received = DateTime.now();
          double? change24h;
          List<double>? sparkline;
          // Reuse chart history or fetch a bounded 24-hour series from Cake.
          // Never invent percentage changes or chart points when history is missing.
          if (valid && current()) {
            try {
              final baseline = DateTime.now().subtract(const Duration(hours: 24));
              var history = await PriceData.get(
                fiat,
                asset,
                baseline.subtract(const Duration(minutes: 15)),
                DateTime.now(),
              );
              if (history.length < 2 && current()) {
                history = await PriceApiClient.getPrices(
                  PriceRequest(
                    from: fiat,
                    to: asset,
                    beginTime: baseline.subtract(const Duration(minutes: 15)),
                    interval: const Duration(minutes: 15),
                  ),
                  torOnly: mode == FiatApiMode.torOnly,
                ).timeout(const Duration(seconds: 15), onTimeout: () => <PriceData>[]);
              }
              history.sort((a, b) => b.time.compareTo(a.time));
              final baselineSamples = history
                  .where(
                    (point) =>
                        !point.time.isAfter(baseline) &&
                        !point.time.isBefore(baseline.subtract(const Duration(minutes: 15))),
                  )
                  .toList();
              final previous = baselineSamples.isEmpty
                  ? null
                  : double.tryParse(baselineSamples.first.quote.toString());
              final samples = history.reversed
                  .map((point) => double.tryParse(point.quote.toString()))
                  .whereType<double>()
                  .where((price) => price.isFinite && price > 0)
                  .toList();
              if (samples.length >= 2) {
                final step = (samples.length / 24).ceil();
                sparkline = [for (var i = 0; i < samples.length; i += step) samples[i], value];
              }
              if (previous != null && previous.isFinite && previous > 0) {
                final change = (value / previous - 1) * 100;
                if (change.isFinite) {
                  change24h = change;
                }
              }
            } catch (_) {
              /* A missing history point is not a zero-percent change. */
            }
          }
          return <String, dynamic>{
            "id": id,
            "symbol": asset.title,
            "price": valid ? value : null,
            "updatedAt": valid ? received.millisecondsSinceEpoch / 1000 : null,
            "failed": !valid,
            "change24h": change24h,
            "history": sparkline,
          };
        },
      );
      if (rows == null || !current()) {
        return;
      }
      await _publish(rows);
    } catch (_) {
      // A database/startup error must not erase the last good native snapshot.
      debugPrint("Market widgets: refresh unavailable; preserving cached quotes.");
    } finally {
      _busy = false;
      if (generation != _generation) {
        unawaited(refresh());
      }
    }
  }
}
