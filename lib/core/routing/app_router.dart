import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../features/authentication/data/auth_repository.dart';
import '../../features/authentication/presentation/login_screen.dart';
import '../../features/dashboard/presentation/home_screen.dart';
import '../../features/users/presentation/users_screen.dart';
import '../../features/catalog/presentation/master_data_screen.dart';
import '../../features/inventory/presentation/inventory_screen.dart';
import '../../features/purchasing/presentation/purchase_orders_screen.dart';
import '../../features/purchasing/presentation/shipments_screen.dart';
import '../../features/purchasing/presentation/receiving_screen.dart';
import '../../features/sales/presentation/sales_invoices_screen.dart';
import '../../features/expenses/presentation/expenses_screen.dart';
import '../../features/reports/presentation/reports_screen.dart';
import '../../features/sales/presentation/customer_statements_screen.dart';
import '../../features/purchasing/presentation/supplier_statements_screen.dart';
import '../../features/settings/presentation/settings_screen.dart';
import '../../features/warehouses/presentation/warehouses_screen.dart';
import '../../features/notifications/presentation/notifications_screen.dart';
import '../../features/inventory/presentation/stock_movements_screen.dart';

final appRouterProvider = Provider<GoRouter>((ref) {
  final auth = ref.watch(authStateProvider);
  final router = GoRouter(
    initialLocation: '/home',
    routes: [
      GoRoute(path: '/login', builder: (_, _) => const LoginScreen()),
      GoRoute(path: '/reset', builder: (_, _) => const ResetPasswordScreen()),
      GoRoute(path: '/home', builder: (_, _) => const HomeScreen()),
      GoRoute(path: '/users', builder: (_, _) => const UsersScreen()),
      GoRoute(
        path: '/products',
        builder: (_, _) => const MasterDataScreen(
          collection: 'products',
          selectedRoute: '/products',
        ),
      ),
      GoRoute(
        path: '/categories',
        builder: (_, _) => const MasterDataScreen(
          collection: 'categories',
          selectedRoute: '/categories',
        ),
      ),
      GoRoute(
        path: '/suppliers',
        builder: (_, _) => const MasterDataScreen(
          collection: 'suppliers',
          selectedRoute: '/suppliers',
        ),
      ),
      GoRoute(
        path: '/customers',
        builder: (_, _) => const MasterDataScreen(
          collection: 'customers',
          selectedRoute: '/customers',
        ),
      ),
      GoRoute(path: '/inventory', builder: (_, _) => const InventoryScreen()),
      GoRoute(
        path: '/movements',
        builder: (_, _) => const StockMovementsScreen(),
      ),
      GoRoute(
        path: '/purchases',
        builder: (_, _) => const PurchaseOrdersScreen(),
      ),
      GoRoute(path: '/shipments', builder: (_, _) => const ShipmentsScreen()),
      GoRoute(path: '/receiving', builder: (_, _) => const ReceivingScreen()),
      GoRoute(path: '/sales', builder: (_, _) => const SalesInvoicesScreen()),
      GoRoute(path: '/expenses', builder: (_, _) => const ExpensesScreen()),
      GoRoute(path: '/reports', builder: (_, _) => const ReportsScreen()),
      GoRoute(
        path: '/statements',
        builder: (_, _) => const CustomerStatementsScreen(),
      ),
      GoRoute(
        path: '/supplier-statements',
        builder: (_, _) => const SupplierStatementsScreen(),
      ),
      GoRoute(path: '/warehouses', builder: (_, _) => const WarehousesScreen()),
      GoRoute(path: '/settings', builder: (_, _) => const SettingsScreen()),
      GoRoute(
        path: '/notifications',
        builder: (_, _) => const NotificationsScreen(),
      ),
    ],
    redirect: (context, state) {
      if (auth.isLoading) return null;
      final signedIn = auth.value != null;
      final publicPage =
          state.matchedLocation == '/login' ||
          state.matchedLocation == '/reset';
      if (!signedIn && !publicPage) return '/login';
      if (signedIn && publicPage) return '/home';
      return null;
    },
  );
  ref.onDispose(router.dispose);
  return router;
});
