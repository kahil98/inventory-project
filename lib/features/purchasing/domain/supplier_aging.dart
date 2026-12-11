String supplierAgingBucket({
  required DateTime paymentDueDate,
  required DateTime asOf,
}) {
  final dueDay = DateTime.utc(
    paymentDueDate.year,
    paymentDueDate.month,
    paymentDueDate.day,
  );
  final asOfDay = DateTime.utc(asOf.year, asOf.month, asOf.day);
  final overdueDays = asOfDay.difference(dueDay).inDays;
  if (overdueDays <= 0) return 'Not due';
  if (overdueDays <= 30) return '1–30 days overdue';
  if (overdueDays <= 60) return '31–60 days overdue';
  if (overdueDays <= 90) return '61–90 days overdue';
  return 'Over 90 days overdue';
}
