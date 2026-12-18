import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../core/app_state.dart';
import '../data/models.dart';
import 'common.dart';
import 'customers_screen.dart';
import 'more_screen.dart';
import 'orders_screen.dart';
import 'products_screen.dart';
import 'reports_screen.dart';
import 'sell_screen.dart';
import 'sub_gate.dart';

class _Tab {
  final String key;
  final IconData icon;
  final Widget page;
  const _Tab(this.key, this.icon, this.page);
}

class HomeShell extends StatefulWidget {
  const HomeShell({super.key});
  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _i = 0;

  @override
  Widget build(BuildContext context) {
    final me = context.watch<AppState>().user!;
    return SubGate(isOwner: me.role == Role.owner, sellPage: const SellScreen(), child: _shell(context));
  }

  Widget _shell(BuildContext context) {
    final t = context.t;
    final me = context.watch<AppState>().user!;
    final tabs = <_Tab>[
      if (me.has(Perm.sell)) const _Tab('sell', Icons.point_of_sale, SellScreen()),
      const _Tab('products', Icons.inventory_2, ProductsScreen()),
      if (me.has(Perm.orders)) const _Tab('orders', Icons.assignment, OrdersScreen()),
      if (me.has(Perm.customers)) const _Tab('customers', Icons.people, CustomersScreen()),
      if (me.has(Perm.reports)) const _Tab('reports', Icons.insights, ReportsScreen()),
      const _Tab('more', Icons.menu, MoreScreen()),
    ];
    final idx = _i.clamp(0, tabs.length - 1).toInt();
    final body = IndexedStack(index: idx, children: [for (final tab in tabs) tab.page]);
    // A PC or tablet in landscape: menu on the left, the screen fills the rest.
    final width = MediaQuery.of(context).size.width;
    if (width >= 900) {
      return Scaffold(
        body: Row(children: [
          NavigationRail(
            selectedIndex: idx,
            extended: width >= 1200,
            minExtendedWidth: 190,
            labelType: width >= 1200 ? NavigationRailLabelType.none : NavigationRailLabelType.all,
            onDestinationSelected: (i) => setState(() => _i = i),
            destinations: [
              for (final tab in tabs) NavigationRailDestination(icon: Icon(tab.icon), label: Text(t(tab.key))),
            ],
          ),
          const VerticalDivider(width: 1),
          Expanded(child: body),
        ]),
      );
    }
    return Scaffold(
      body: body,
      bottomNavigationBar: NavigationBar(
        selectedIndex: idx,
        labelBehavior: tabs.length > 5
            ? NavigationDestinationLabelBehavior.onlyShowSelected
            : NavigationDestinationLabelBehavior.alwaysShow,
        onDestinationSelected: (i) => setState(() => _i = i),
        destinations: [
          for (final tab in tabs) NavigationDestination(icon: Icon(tab.icon), label: t(tab.key)),
        ],
      ),
    );
  }
}
