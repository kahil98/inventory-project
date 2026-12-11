enum AppRole {
  administrator('administrator', 'Administrator'),
  manager('manager', 'Manager'),
  warehouse('warehouse', 'Warehouse employee'),
  sales('sales', 'Sales employee'),
  accountant('accountant', 'Accountant');

  const AppRole(this.key, this.label);
  final String key;
  final String label;

  static AppRole? fromKey(Object? value) {
    for (final role in values) {
      if (role.key == value) return role;
    }
    return null;
  }
}
