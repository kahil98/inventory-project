import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/widgets/app_shell.dart';
import '../../authentication/data/auth_repository.dart';
import '../../inventory/presentation/inventory_screen.dart';
import '../../settings/data/settings_repository.dart';

class HomeScreen extends ConsumerWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final role = ref.watch(currentRoleProvider);
    return role.when(
      loading: () =>
          const Scaffold(body: Center(child: CircularProgressIndicator())),
      error: (error, _) => Scaffold(
        body: Center(child: Text('Could not load your access role: $error')),
      ),
      data: (value) {
        if (value == null) {
          return Scaffold(
            appBar: AppBar(
              actions: [
                IconButton(
                  tooltip: 'Sign out',
                  icon: const Icon(Icons.logout),
                  onPressed: () => ref.read(authRepositoryProvider).signOut(),
                ),
              ],
            ),
            body: const Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text(
                  'Your account is waiting for an administrator to assign a role.',
                ),
              ),
            ),
          );
        }
        final email = ref.watch(authStateProvider).value?.email ?? '';
        return AppShell(
          title: 'Overview',
          role: value,
          selectedRoute: '/home',
          child: ListView(
            padding: const EdgeInsets.all(24),
            children: [
              Text(
                'Welcome',
                style: Theme.of(context).textTheme.headlineMedium,
              ),
              const SizedBox(height: 8),
              Text(email, style: Theme.of(context).textTheme.bodyLarge),
              const SizedBox(height: 24),
              Wrap(
                spacing: 16,
                runSpacing: 16,
                children: [
                  _InfoCard(
                    label: 'Your role',
                    value: value.label,
                    icon: Icons.verified_user_outlined,
                  ),
                ],
              ),
              const SizedBox(height: 32),
              const _LiveMetrics(),
              const SizedBox(height: 32),
              Text(
                'Business workflows',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 8),
              const Text(
                'Manage purchasing, shipment tracking, goods receiving, stock movements, '
                'sales invoices, customer and supplier payments, statements, expenses, '
                'and live reports from the navigation menu.',
              ),
            ],
          ),
        );
      },
    );
  }
}

class _LiveMetrics extends ConsumerWidget {
  const _LiveMetrics();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final products = ref.watch(inventoryProductsProvider);
    final balances = ref.watch(inventoryBalancesProvider);
    final settings = ref.watch(businessSettingsProvider);
    final globalThreshold =
        (settings.asData?.value.data()?['lowStockThreshold'] as num?)
            ?.toInt() ??
        0;
    if (products.isLoading || balances.isLoading) {
      return const Padding(
        padding: EdgeInsets.all(24),
        child: Center(child: CircularProgressIndicator()),
      );
    }
    final error = products.error ?? balances.error;
    if (error != null) {
      return Text('Live inventory metrics are unavailable: $error');
    }
    final active = (products.asData?.value ?? const [])
        .where((doc) => doc.data()['active'] != false)
        .toList();
    final quantityByProduct = <String, int>{};
    var inventoryValueMinor = 0;
    for (final doc in balances.asData?.value ?? const []) {
      final data = doc.data();
      final productId = data['productId'];
      if (productId is! String) continue;
      quantityByProduct.update(
        productId,
        (quantity) => quantity + ((data['onHand'] as num?)?.toInt() ?? 0),
        ifAbsent: () => (data['onHand'] as num?)?.toInt() ?? 0,
      );
      inventoryValueMinor +=
          (data['inventoryValueMinor'] as num?)?.toInt() ?? 0;
    }
    final out = active
        .where((doc) => (quantityByProduct[doc.id] ?? 0) <= 0)
        .length;
    final low = active.where((doc) {
      final stock = quantityByProduct[doc.id] ?? 0;
      final productMinimum = (doc.data()['minimumStock'] as num?)?.toInt() ?? 0;
      final minimum = productMinimum > 0 ? productMinimum : globalThreshold;
      return stock > 0 && stock <= minimum;
    }).length;
    final units = quantityByProduct.values.fold<int>(
      0,
      (total, value) => total + value,
    );
    return Wrap(
      spacing: 16,
      runSpacing: 16,
      children: [
        _InfoCard(
          label: 'Active products',
          value: '${active.length}',
          icon: Icons.inventory_2_outlined,
        ),
        _InfoCard(
          label: 'Units on hand',
          value: '$units',
          icon: Icons.warehouse_outlined,
        ),
        _InfoCard(
          label: 'Low stock',
          value: '$low',
          icon: Icons.warning_amber_outlined,
        ),
        _InfoCard(
          label: 'Out of stock',
          value: '$out',
          icon: Icons.remove_shopping_cart_outlined,
        ),
        _InfoCard(
          label: 'Inventory value',
          value: 'USD ${(inventoryValueMinor / 100).toStringAsFixed(2)}',
          icon: Icons.account_balance_wallet_outlined,
        ),
      ],
    );
  }
}

class _InfoCard extends StatelessWidget {
  const _InfoCard({
    required this.label,
    required this.value,
    required this.icon,
  });
  final String label;
  final String value;
  final IconData icon;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 260,
    child: Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, color: Theme.of(context).colorScheme.primary),
            const SizedBox(height: 18),
            Text(label, style: Theme.of(context).textTheme.labelLarge),
            const SizedBox(height: 4),
            Text(value, style: Theme.of(context).textTheme.titleMedium),
          ],
        ),
      ),
    ),
  );
}
