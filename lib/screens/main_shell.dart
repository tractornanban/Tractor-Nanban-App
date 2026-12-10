import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/theme/app_theme.dart';
import '../providers/app_provider.dart';
import '../widgets/custom_bottom_navigation.dart';
import '../widgets/smart_banner_ad.dart';
import 'home/home_screen.dart';
import 'implements/implements_screen.dart';
import 'invoice/invoice_screen.dart';
import 'more/more_screen.dart';
import 'party/party_screen.dart';

class MainShell extends StatefulWidget {
  const MainShell({super.key});

  @override
  State<MainShell> createState() => _MainShellState();
}

class _MainShellState extends State<MainShell> {
  final List<GlobalKey<NavigatorState>> _navigatorKeys = List.generate(
    5,
    (_) => GlobalKey<NavigatorState>(),
  );
  final Set<int> _visitedTabs = {0};

  void _onTabTapped(int index, AppProvider provider) {
    _visitedTabs.add(index);
    if (provider.currentTabIndex == index) {
      // Pop back to root of the current tab when tapping the active tab
      _navigatorKeys[index].currentState?.popUntil((route) => route.isFirst);
    } else {
      provider.setTabIndex(index);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Consumer<AppProvider>(
      builder: (context, provider, _) {
        final currentIndex = provider.currentTabIndex;
        return PopScope(
          canPop: false,
          onPopInvokedWithResult: (didPop, _) async {
            if (didPop) return;
            final currentNav = _navigatorKeys[currentIndex].currentState;
            if (currentNav != null && currentNav.canPop()) {
              FocusManager.instance.primaryFocus?.unfocus();
              currentNav.pop();
              return;
            }
            if (currentIndex != 0) {
              provider.setTabIndex(0);
            }
          },
          child: Scaffold(
            body: Container(
              decoration: BoxDecoration(
                gradient: Theme.of(context).extension<AppVisualStyle>()?.backgroundGradient,
              ),
              child: IndexedStack(
                index: currentIndex,
                children: [
                  _TabNavigator(
                    navigatorKey: _navigatorKeys[0],
                    root: const HomeScreen(),
                  ),
                  (_visitedTabs.contains(1) || currentIndex == 1)
                      ? _TabNavigator(
                          navigatorKey: _navigatorKeys[1],
                          root: const ImplementsScreen(),
                        )
                      : const SizedBox.shrink(),
                  (_visitedTabs.contains(2) || currentIndex == 2)
                      ? _TabNavigator(
                          navigatorKey: _navigatorKeys[2],
                          root: const PartyScreen(),
                        )
                      : const SizedBox.shrink(),
                  (_visitedTabs.contains(3) || currentIndex == 3)
                      ? _TabNavigator(
                          navigatorKey: _navigatorKeys[3],
                          root: const InvoiceScreen(),
                        )
                      : const SizedBox.shrink(),
                  (_visitedTabs.contains(4) || currentIndex == 4)
                      ? _TabNavigator(
                          navigatorKey: _navigatorKeys[4],
                          root: const MoreScreen(),
                        )
                      : const SizedBox.shrink(),
                ],
              ),
            ),
            bottomNavigationBar: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const SmartBannerAd(),
                CustomBottomNavigation(
                  currentIndex: currentIndex,
                  onTap: (idx) => _onTabTapped(idx, provider),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _TabNavigator extends StatelessWidget {
  final GlobalKey<NavigatorState> navigatorKey;
  final Widget root;

  const _TabNavigator({required this.navigatorKey, required this.root});

  @override
  Widget build(BuildContext context) {
    return Navigator(
      key: navigatorKey,
      onGenerateRoute: (_) => MaterialPageRoute(builder: (_) => root),
    );
  }
}
