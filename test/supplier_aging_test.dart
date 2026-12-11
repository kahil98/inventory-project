import 'package:flutter_test/flutter_test.dart';
import 'package:inventory_erp/features/purchasing/domain/supplier_aging.dart';

void main() {
  final asOf = DateTime(2026, 12, 9, 15);

  test('supplier due dates map to calendar-day aging buckets', () {
    expect(
      supplierAgingBucket(paymentDueDate: DateTime(2026, 12, 10), asOf: asOf),
      'Not due',
    );
    expect(
      supplierAgingBucket(paymentDueDate: DateTime(2026, 12, 9), asOf: asOf),
      'Not due',
    );
    expect(
      supplierAgingBucket(paymentDueDate: DateTime(2026, 12, 8), asOf: asOf),
      '1–30 days overdue',
    );
    expect(
      supplierAgingBucket(paymentDueDate: DateTime(2026, 10, 25), asOf: asOf),
      '31–60 days overdue',
    );
    expect(
      supplierAgingBucket(paymentDueDate: DateTime(2026, 9, 20), asOf: asOf),
      '61–90 days overdue',
    );
    expect(
      supplierAgingBucket(paymentDueDate: DateTime(2026, 8, 1), asOf: asOf),
      'Over 90 days overdue',
    );
  });
}
