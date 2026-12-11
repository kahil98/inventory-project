import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../features/authentication/data/auth_repository.dart';
import '../../features/authentication/domain/app_role.dart';
import '../../features/settings/data/settings_repository.dart';

class _Destination {
  const _Destination(this.path, this.label, this.icon, this.selectedIcon);
  final String path;
  final String label;
  final IconData icon;
  final IconData selectedIcon;
}

class AppShell extends ConsumerWidget {
  const AppShell({
    super.key,
    required this.title,
    required this.child,
    required this.role,
    required this.selectedRoute,
  });

  final String title;
  final Widget child;
  final AppRole role;
  final String selectedRoute;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isArabic = Localizations.localeOf(context).languageCode == 'ar';
    final settingsState = ref.watch(businessSettingsProvider);
    final firestoreConnected =
        settingsState.asData?.value.metadata.isFromCache == false;
    final syncIcon = settingsState.hasError
        ? Icons.cloud_off_outlined
        : settingsState.isLoading
        ? Icons.sync_outlined
        : firestoreConnected
        ? Icons.cloud_done_outlined
        : Icons.cloud_off_outlined;
    final syncLabel = settingsState.hasError
        ? (isArabic ? 'تعذر الاتصال بقاعدة البيانات' : 'Firestore unavailable')
        : settingsState.isLoading
        ? (isArabic ? 'جارٍ الاتصال' : 'Checking sync')
        : firestoreConnected
        ? (isArabic ? 'متصل بقاعدة البيانات' : 'Connected to Firebase')
        : (isArabic
              ? 'غير متصل · قد تظهر بيانات محفوظة'
              : 'Offline · cached data may be shown');
    final isWide = MediaQuery.sizeOf(context).width >= 800;
    final allDestinations = _destinations(role);
    const primaryPaths = {
      '/home',
      '/purchases',
      '/sales',
      '/inventory',
      '/products',
    };
    final destinations = allDestinations
        .where((item) => primaryPaths.contains(item.path))
        .toList();
    final moreDestinations = allDestinations
        .where((item) => !primaryPaths.contains(item.path))
        .toList();
    final selectedIndex = destinations.indexWhere(
      (item) => item.path == selectedRoute,
    );
    final moreIsSelected = moreDestinations.any(
      (item) => item.path == selectedRoute,
    );
    void navigate(_Destination item) => context.go(item.path);
    final content = SafeArea(child: child);
    return Scaffold(
      appBar: AppBar(
        title: Text(_localizedLabel(title, isArabic)),
        actions: [
          Tooltip(
            message: syncLabel,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Icon(syncIcon),
            ),
          ),
          IconButton(
            tooltip: isArabic ? 'تسجيل الخروج' : 'Sign out',
            onPressed: () => ref.read(authRepositoryProvider).signOut(),
            icon: const Icon(Icons.logout),
          ),
        ],
      ),
      drawer: isWide
          ? null
          : Drawer(
              child: ListView(
                children: [
                  DrawerHeader(
                    child: Align(
                      alignment: Alignment.bottomLeft,
                      child: Text(isArabic ? 'نظام المخزون' : 'Inventory ERP'),
                    ),
                  ),
                  for (var index = 0; index < destinations.length; index++)
                    ListTile(
                      leading: Icon(destinations[index].icon),
                      title: Text(
                        _localizedLabel(destinations[index].label, isArabic),
                      ),
                      selected: index == selectedIndex,
                      onTap: () {
                        Navigator.pop(context);
                        navigate(destinations[index]);
                      },
                    ),
                  if (moreDestinations.isNotEmpty)
                    _MoreNavigation(
                      destinations: moreDestinations,
                      isArabic: isArabic,
                      selectedRoute: selectedRoute,
                      initiallyExpanded: moreIsSelected,
                      onSelected: (item) {
                        Navigator.pop(context);
                        navigate(item);
                      },
                    ),
                ],
              ),
            ),
      body: isWide
          ? Row(
              children: [
                SizedBox(
                  width: 248,
                  child: Material(
                    color: Theme.of(context).colorScheme.surfaceContainerLow,
                    child: ListView(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      children: [
                        ListTile(
                          leading: Icon(Icons.inventory_2_outlined),
                          title: Text(
                            isArabic ? 'نظام المخزون' : 'Inventory ERP',
                          ),
                        ),
                        for (
                          var index = 0;
                          index < destinations.length;
                          index++
                        )
                          ListTile(
                            leading: Icon(
                              index == selectedIndex
                                  ? destinations[index].selectedIcon
                                  : destinations[index].icon,
                            ),
                            title: Text(
                              _localizedLabel(
                                destinations[index].label,
                                isArabic,
                              ),
                            ),
                            selected: index == selectedIndex,
                            onTap: () => navigate(destinations[index]),
                          ),
                        if (moreDestinations.isNotEmpty)
                          _MoreNavigation(
                            destinations: moreDestinations,
                            isArabic: isArabic,
                            selectedRoute: selectedRoute,
                            initiallyExpanded: moreIsSelected,
                            onSelected: navigate,
                          ),
                      ],
                    ),
                  ),
                ),
                const VerticalDivider(width: 1),
                Expanded(child: content),
              ],
            )
          : content,
    );
  }
}

class _MoreNavigation extends StatelessWidget {
  const _MoreNavigation({
    required this.destinations,
    required this.isArabic,
    required this.selectedRoute,
    required this.initiallyExpanded,
    required this.onSelected,
  });

  final List<_Destination> destinations;
  final bool isArabic;
  final String selectedRoute;
  final bool initiallyExpanded;
  final ValueChanged<_Destination> onSelected;

  @override
  Widget build(BuildContext context) => ExpansionTile(
    key: PageStorageKey<String>('more-$selectedRoute'),
    initiallyExpanded: initiallyExpanded,
    leading: const Icon(Icons.more_horiz),
    title: Text(_localizedLabel('More', isArabic)),
    children: [
      for (final destination in destinations)
        ListTile(
          contentPadding: const EdgeInsetsDirectional.only(start: 32, end: 16),
          leading: Icon(
            destination.path == selectedRoute
                ? destination.selectedIcon
                : destination.icon,
          ),
          title: Text(_localizedLabel(destination.label, isArabic)),
          selected: destination.path == selectedRoute,
          onTap: () => onSelected(destination),
        ),
    ],
  );
}

String _localizedLabel(String label, bool isArabic) {
  if (!isArabic) return label;
  return const {
        'Overview': 'نظرة عامة',
        'Home': 'الرئيسية',
        'More': 'المزيد',
        'Products': 'المنتجات',
        'Categories': 'الفئات',
        'Suppliers': 'الموردون',
        'Customers': 'العملاء',
        'Purchases': 'المشتريات',
        'Purchase orders': 'طلبات الشراء',
        'China purchasing': 'مشتريات الصين',
        'Shipments': 'الشحنات',
        'Receiving': 'استلام البضائع',
        'Sales': 'المبيعات',
        'Sales invoices': 'فواتير المبيعات',
        'Expenses': 'المصروفات',
        'Reports': 'التقارير',
        'Reports & analytics': 'التقارير والتحليلات',
        'Statements': 'كشوف العملاء',
        'Customer statements': 'كشوف العملاء',
        'Supplier statements': 'كشوف الموردين',
        'Warehouses': 'المستودعات',
        'Notifications': 'التنبيهات',
        'Inventory': 'المخزون',
        'Stock movements': 'حركات المخزون',
        'Users': 'المستخدمون',
        'Settings': 'الإعدادات',
        'System settings': 'إعدادات النظام',
        'Business profile': 'ملف النشاط التجاري',
      }[label] ??
      label;
}

List<_Destination> _destinations(AppRole role) => [
  const _Destination(
    '/home',
    'Home',
    Icons.dashboard_outlined,
    Icons.dashboard,
  ),
  if ({
    AppRole.administrator,
    AppRole.manager,
    AppRole.warehouse,
    AppRole.sales,
    AppRole.accountant,
  }.contains(role))
    const _Destination(
      '/products',
      'Products',
      Icons.inventory_2_outlined,
      Icons.inventory_2,
    ),
  if ({
    AppRole.administrator,
    AppRole.manager,
    AppRole.warehouse,
  }.contains(role))
    const _Destination(
      '/categories',
      'Categories',
      Icons.category_outlined,
      Icons.category,
    ),
  if ({
    AppRole.administrator,
    AppRole.manager,
    AppRole.warehouse,
    AppRole.accountant,
  }.contains(role))
    const _Destination(
      '/suppliers',
      'Suppliers',
      Icons.local_shipping_outlined,
      Icons.local_shipping,
    ),
  if ({
    AppRole.administrator,
    AppRole.manager,
    AppRole.sales,
    AppRole.accountant,
  }.contains(role))
    const _Destination(
      '/customers',
      'Customers',
      Icons.people_outline,
      Icons.people,
    ),
  if ({
    AppRole.administrator,
    AppRole.manager,
    AppRole.warehouse,
    AppRole.accountant,
  }.contains(role))
    const _Destination(
      '/purchases',
      'Purchases',
      Icons.shopping_cart_outlined,
      Icons.shopping_cart,
    ),
  if ({
    AppRole.administrator,
    AppRole.manager,
    AppRole.warehouse,
  }.contains(role))
    const _Destination(
      '/shipments',
      'Shipments',
      Icons.local_shipping_outlined,
      Icons.local_shipping,
    ),
  if ({
    AppRole.administrator,
    AppRole.manager,
    AppRole.warehouse,
  }.contains(role))
    const _Destination(
      '/receiving',
      'Receiving',
      Icons.move_to_inbox_outlined,
      Icons.move_to_inbox,
    ),
  if ({
    AppRole.administrator,
    AppRole.manager,
    AppRole.sales,
    AppRole.accountant,
  }.contains(role))
    const _Destination(
      '/sales',
      'Sales',
      Icons.point_of_sale_outlined,
      Icons.point_of_sale,
    ),
  if ({
    AppRole.administrator,
    AppRole.manager,
    AppRole.accountant,
  }.contains(role)) ...[
    const _Destination(
      '/expenses',
      'Expenses',
      Icons.request_quote_outlined,
      Icons.request_quote,
    ),
    const _Destination(
      '/reports',
      'Reports',
      Icons.analytics_outlined,
      Icons.analytics,
    ),
  ],
  if ({
    AppRole.administrator,
    AppRole.manager,
    AppRole.sales,
    AppRole.accountant,
  }.contains(role))
    const _Destination(
      '/statements',
      'Statements',
      Icons.account_balance_wallet_outlined,
      Icons.account_balance_wallet,
    ),
  if ({
    AppRole.administrator,
    AppRole.manager,
    AppRole.accountant,
  }.contains(role))
    const _Destination(
      '/supplier-statements',
      'Supplier statements',
      Icons.request_page_outlined,
      Icons.request_page,
    ),
  if ({
    AppRole.administrator,
    AppRole.manager,
    AppRole.warehouse,
  }.contains(role))
    const _Destination(
      '/warehouses',
      'Warehouses',
      Icons.warehouse_outlined,
      Icons.warehouse,
    ),
  if ({
    AppRole.administrator,
    AppRole.manager,
    AppRole.warehouse,
    AppRole.accountant,
  }.contains(role))
    const _Destination(
      '/notifications',
      'Notifications',
      Icons.notifications_outlined,
      Icons.notifications,
    ),
  const _Destination(
    '/inventory',
    'Inventory',
    Icons.warehouse_outlined,
    Icons.warehouse,
  ),
  if ({
    AppRole.administrator,
    AppRole.manager,
    AppRole.warehouse,
    AppRole.accountant,
  }.contains(role))
    const _Destination(
      '/movements',
      'Stock movements',
      Icons.swap_vert_circle_outlined,
      Icons.swap_vert_circle,
    ),
  if (role == AppRole.administrator)
    const _Destination(
      '/users',
      'Users',
      Icons.manage_accounts_outlined,
      Icons.manage_accounts,
    ),
  if (role == AppRole.administrator)
    const _Destination(
      '/settings',
      'Settings',
      Icons.settings_outlined,
      Icons.settings,
    ),
];
