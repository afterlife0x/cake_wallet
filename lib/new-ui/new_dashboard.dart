import 'dart:io';

import 'package:cake_wallet/di.dart';
import 'package:cake_wallet/multisig/multisig_host.dart';
import "package:cake_wallet/new-ui/modal_transition_snapshot.dart";
import "package:cake_wallet/new-ui/page_open_listener.dart";
import "package:cake_wallet/new-ui/page_open_listener.dart";
import 'package:cake_wallet/new-ui/pages/charts_page.dart';
import 'package:cake_wallet/new-ui/pages/home_page.dart';
import "package:cake_wallet/new-ui/widgets/wallet_removal_popup.dart";
import 'package:cake_wallet/src/screens/contact/contact_list_page.dart';
import 'package:cake_wallet/src/screens/dashboard/pages/cake_features_page.dart';
import 'package:cake_wallet/src/screens/dashboard/widgets/new_main_navbar_widget.dart';
import 'package:cake_wallet/src/screens/wallet_connect/services/bottom_sheet_service.dart';
import 'package:cake_wallet/src/screens/wallet_connect/widgets/bottom_sheet/bottom_sheet_listener_widget.dart';
import 'package:cake_wallet/src/screens/wallet_list/wallet_list_page.dart';
import 'package:cake_wallet/src/widgets/vulnerable_seeds_popup.dart';
import 'package:cake_wallet/utils/show_pop_up.dart';
import 'package:flutter/material.dart';
import 'package:mobx/mobx.dart';
import 'package:modal_bottom_sheet/modal_bottom_sheet.dart';

import '../view_model/dashboard/dashboard_view_model.dart';

class NewDashboard extends StatefulWidget {
  NewDashboard({
    super.key,
    required this.dashboardViewModel,
    required this.bottomSheetService,
  });

  final DashboardViewModel dashboardViewModel;
  final BottomSheetService bottomSheetService;

  final List<Widget> dashboardPageWidgets = [
    getIt.get<NewHomePage>(),
    getIt.get<WalletListPage>(),
    getIt.get<ContactListPage>(),
    getIt.get<CakeFeaturesPage>(),
    getIt.get<ChartsPage>()
  ];

  @override
  State<NewDashboard> createState() => _NewDashboardState();
}

class _NewDashboardState extends State<NewDashboard> {
  int _selectedPage = 0;

  @override
  void initState() {
    super.initState();
    reaction((_) => widget.dashboardViewModel.appStore.wallet, (_) {
      setState(() {
        _selectedPage = 0;
      });
      _showWalletRemovalPopup(context);
    });

    // A multisig group, or the wallet, chosen in the wallet list is shown
    // on the main screen, as a newly loaded wallet is.
    CakeMultisigMode.instance.homeRequests.addListener(_showHome);

    _showVulnerableSeedsPopup(context);
    _showWalletRemovalPopup(context);
  }

  void _showHome() {
    if (mounted && _selectedPage != 0) setState(() => _selectedPage = 0);
  }

  @override
  void dispose() {
    CakeMultisigMode.instance.homeRequests.removeListener(_showHome);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return BottomSheetListener(
      bottomSheetService: widget.bottomSheetService,
      child: CupertinoScaffold(
        body: ModalTransitionSnapshot(
          child: Material(
            key: ValueKey("new_dashboard_page_key"),
            child: Stack(
              alignment: Alignment.bottomCenter,
              children: [
                // widget.dashboardPageWidgets[_selectedPage],
                IndexedStack(
                  index: _selectedPage,
                  children: [
                    for (int i = 0; i < widget.dashboardPageWidgets.length; i++)
                      TickerMode(enabled: i == _selectedPage, child: widget.dashboardPageWidgets[i]),
                  ],
                ),
                IgnorePointer(
                  child: Container(
                    height: 150,
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: <Color>[
                          Theme.of(context).colorScheme.surfaceDim.withAlpha(5),
                          Theme.of(context).colorScheme.surfaceDim.withAlpha(50),
                          Theme.of(context).colorScheme.surfaceDim.withAlpha(100),
                          Theme.of(context).colorScheme.surfaceDim.withAlpha(150),
                          Theme.of(context).colorScheme.surfaceDim.withAlpha(200),
                          Theme.of(context).colorScheme.surfaceDim.withAlpha(200),
                        ],
                      ),
                    ),
                  ),
                ),
                // Invisible pointer-absorbing strip behind the nav bar: it must not
                // be reachable by screen-reader traversal either.
                ExcludeSemantics(
                  child: SafeArea(
                    bottom: !(Platform.isIOS),
                    child: SizedBox(
                      width: double.infinity,
                      height: NewMainNavBar.barHeight + NewMainNavBar.barBottomPadding,
                      child: AbsorbPointer(
                        absorbing: true,
                        child: Container(color: Colors.transparent),
                      ),
                    ),
                  ),
                ),
                NewMainNavBar(
                  dashboardViewModel: widget.dashboardViewModel,
                  selectedIndex: _selectedPage,
                  onItemTap: (index) {
                    setState(() {
                      _selectedPage = index;
                    });
                    if (widget.dashboardPageWidgets[_selectedPage] case PageOpenListener page) {
                      page.onPageOpen();
                    }
                  },
                )
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _showVulnerableSeedsPopup(BuildContext context) async {
    final List<String> affectedWalletNames = await widget.dashboardViewModel.checkAffectedWallets();

    if (affectedWalletNames.isNotEmpty) {
      Future<void>.delayed(
        Duration(seconds: 1),
        () {
          if (context.mounted) {
            showPopUp<void>(
              context: context,
              builder: (BuildContext context) {
                return VulnerableSeedsPopup(affectedWalletNames);
              },
            );
          }
        },
      );
    }
  }

  Future<void> _showWalletRemovalPopup(BuildContext context) async {
    if(await widget.dashboardViewModel.shouldShowRemovalPopup()) {
      await Future.delayed(const Duration(seconds: 1));
      final toBeRemoved = await widget.dashboardViewModel.walletsToBeRemoved;
      if(context.mounted) {
        await showPopUp<void>(context: context, builder: (context)=>WalletRemovalPopup(affectedWallets: toBeRemoved,));
      }
    }
  }
}
