import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/widgets/app_shell.dart';
import '../../authentication/data/auth_repository.dart';
import '../../authentication/domain/app_role.dart';
import '../../inventory/presentation/inventory_screen.dart';
import '../../purchasing/presentation/purchase_orders_screen.dart';
import '../../sales/presentation/sales_invoices_screen.dart';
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
        final isArabic = Localizations.localeOf(context).languageCode == 'ar';
        final canRecordPurchase = {
          AppRole.administrator,
          AppRole.manager,
        }.contains(value);
        final canRecordSale = {
          AppRole.administrator,
          AppRole.manager,
          AppRole.sales,
        }.contains(value);
        return AppShell(
          title: 'Home',
          role: value,
          selectedRoute: '/home',
          child: ListView(
            padding: const EdgeInsets.all(24),
            children: [
              Text(
                isArabic ? 'مرحباً' : 'Welcome',
                style: Theme.of(context).textTheme.headlineMedium,
              ),
              const SizedBox(height: 8),
              Text(
                isArabic
                    ? 'سجّل ما تشتريه وما تبيعه، وتابع الكمية المتوفرة.'
                    : 'Record what you buy and sell, and keep an eye on stock.',
                style: Theme.of(context).textTheme.bodyLarge,
              ),
              const SizedBox(height: 24),
              Wrap(
                spacing: 16,
                runSpacing: 16,
                children: [
                  _QuickActionCard(
                    title: isArabic ? 'المشتريات' : 'Purchases',
                    description: isArabic
                        ? 'سجّل الأصناف التي تشتريها، واستلمها لتحديث المخزون.'
                        : 'Record items you buy. Receive them to add them to stock.',
                    icon: Icons.shopping_cart_outlined,
                    actionLabel: canRecordPurchase
                        ? (isArabic ? 'شراء جديد' : 'Record purchase')
                        : (isArabic ? 'عرض المشتريات' : 'View purchases'),
                    onAction: canRecordPurchase
                        ? () => showPurchaseOrderForm(context)
                        : () => context.go('/purchases'),
                    onViewAll: () => context.go('/purchases'),
                    viewAllLabel: isArabic ? 'كل المشتريات' : 'View purchases',
                  ),
                  _QuickActionCard(
                    title: isArabic ? 'المبيعات' : 'Sales',
                    description: isArabic
                        ? 'سجّل الأصناف التي تبيعها، وأكّد البيع لخصمها من المخزون.'
                        : 'Record items you sell. Confirm the sale to deduct stock.',
                    icon: Icons.point_of_sale_outlined,
                    actionLabel: canRecordSale
                        ? (isArabic ? 'بيع جديد' : 'Record sale')
                        : (isArabic ? 'عرض المبيعات' : 'View sales'),
                    onAction: canRecordSale
                        ? () => showSalesInvoiceForm(context, value)
                        : () => context.go('/sales'),
                    onViewAll: () => context.go('/sales'),
                    viewAllLabel: isArabic ? 'كل المبيعات' : 'View sales',
                  ),
                ],
              ),
              const SizedBox(height: 24),
              Text(
                isArabic ? 'المخزون' : 'Stock at a glance',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 12),
              _LiveMetrics(isArabic: isArabic),
              const SizedBox(height: 16),
              Wrap(
                spacing: 12,
                runSpacing: 8,
                children: [
                  OutlinedButton.icon(
                    onPressed: () => context.go('/products'),
                    icon: const Icon(Icons.inventory_2_outlined),
                    label: Text(isArabic ? 'إدارة الأصناف' : 'Manage products'),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => context.go('/inventory'),
                    icon: const Icon(Icons.warehouse_outlined),
                    label: Text(isArabic ? 'عرض المخزون' : 'View stock'),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}

class _QuickActionCard extends StatelessWidget {
  const _QuickActionCard({
    required this.title,
    required this.description,
    required this.icon,
    required this.actionLabel,
    required this.onAction,
    required this.onViewAll,
    required this.viewAllLabel,
  });

  final String title;
  final String description;
  final IconData icon;
  final String actionLabel;
  final VoidCallback onAction;
  final VoidCallback onViewAll;
  final String viewAllLabel;

  @override
  Widget build(BuildContext context) {
    final screenWidth = MediaQuery.sizeOf(context).width;
    final cardWidth = screenWidth < 400 ? screenWidth - 48 : 360.0;
    return SizedBox(
      width: cardWidth,
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                icon,
                size: 32,
                color: Theme.of(context).colorScheme.primary,
              ),
              const SizedBox(height: 16),
              Text(title, style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 8),
              Text(description),
              const SizedBox(height: 16),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  FilledButton.icon(
                    onPressed: onAction,
                    icon: const Icon(Icons.add),
                    label: Text(actionLabel),
                  ),
                  TextButton(onPressed: onViewAll, child: Text(viewAllLabel)),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _LiveMetrics extends ConsumerWidget {
  const _LiveMetrics({required this.isArabic});
  final bool isArabic;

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
    for (final doc in balances.asData?.value ?? const []) {
      final data = doc.data();
      final productId = data['productId'];
      if (productId is! String) continue;
      quantityByProduct.update(
        productId,
        (quantity) => quantity + ((data['onHand'] as num?)?.toInt() ?? 0),
        ifAbsent: () => (data['onHand'] as num?)?.toInt() ?? 0,
      );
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
          label: isArabic ? 'أصناف نشطة' : 'Products',
          value: '${active.length}',
          icon: Icons.inventory_2_outlined,
        ),
        _InfoCard(
          label: isArabic ? 'الكمية المتوفرة' : 'Units in stock',
          value: '$units',
          icon: Icons.warehouse_outlined,
        ),
        _InfoCard(
          label: isArabic ? 'مخزون منخفض' : 'Low stock',
          value: '$low',
          icon: Icons.warning_amber_outlined,
        ),
        _InfoCard(
          label: isArabic ? 'نفد المخزون' : 'Out of stock',
          value: '$out',
          icon: Icons.remove_shopping_cart_outlined,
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
    width: 220,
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
