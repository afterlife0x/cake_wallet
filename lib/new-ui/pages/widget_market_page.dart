import 'package:cake_wallet/generated/i18n.dart';
import 'package:cake_wallet/entities/fiat_api_mode.dart';
import 'package:cake_wallet/di.dart';
import 'package:cake_wallet/new-ui/pages/charts_page.dart';
import 'package:cake_wallet/new-ui/model/charts/charts_asset.dart';
import 'package:cake_wallet/new-ui/viewmodels/charts/charts_bloc.dart';
import 'package:cake_wallet/new-ui/widgets/charts_page/chart_modal.dart';
import 'package:cw_core/crypto_currency.dart';
import 'package:flutter/material.dart';

/// Entered through the normal authenticated deep-link path. Resolve only assets
/// from the known market catalogue; never interpret a widget URL as a payment request.
class WidgetMarketPage extends StatefulWidget {
  const WidgetMarketPage({this.assetID, super.key});
  final String? assetID;
  @override
  State<WidgetMarketPage> createState() => _WidgetMarketPageState();
}

class _WidgetMarketPageState extends State<WidgetMarketPage> {
  late final ChartsBloc _bloc = getIt.get<ChartsBloc>()..add(Init());
  CryptoCurrency? _asset;
  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      if (_bloc.appStore.settingsStore.fiatApiMode == FiatApiMode.disabled) return;
      final id = widget.assetID;
      if (id != null && id.startsWith('crypto.')) {
        final known = CryptoCurrency.all.where((coin) => coin.apiString == id);
        if (known.isNotEmpty && mounted) {
          setState(() => _asset = known.first);
          return;
        }
      }
      final assets = await ChartsAsset.get();
      for (final asset in assets) {
        if (asset.asset.apiString == widget.assetID && mounted) {
          setState(() => _asset = asset.asset);
          break;
        }
      }
    } catch (_) {/* ChartsPage handles unavailable/startup state. */}
  }

  @override
  void dispose() {
    _bloc.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: _asset == null ? AppBar(title: Text(S.of(context).charts)) : null,
        body: _asset == null
            ? ChartsPage(chartsBloc: _bloc)
            : ChartModal(bloc: _bloc, currency: _asset!, isFavorite: false),
      );
}
