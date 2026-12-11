const _maxSafeInteger = 9007199254740991;

int transactionInteger(
  Object? value,
  String label, {
  int minimum = 0,
  int maximum = _maxSafeInteger,
}) {
  final parsed = switch (value) {
    int number => number,
    num number when number.isFinite && number == number.roundToDouble() =>
      number.toInt(),
    _ => null,
  };
  if (parsed == null || parsed < minimum || parsed > maximum) {
    throw ArgumentError('$label is invalid.');
  }
  return parsed;
}

int transactionLineTotal(
  int quantity,
  int unitPriceMinor,
  int discountMinor,
  int taxMinor,
) {
  final subtotal = BigInt.from(quantity) * BigInt.from(unitPriceMinor);
  if (BigInt.from(discountMinor) > subtotal || taxMinor < 0) {
    throw ArgumentError('Discount or tax is invalid.');
  }
  final total = subtotal - BigInt.from(discountMinor) + BigInt.from(taxMinor);
  if (total > BigInt.from(_maxSafeInteger)) {
    throw ArgumentError('Line total exceeds supported precision.');
  }
  return total.toInt();
}

int transactionTaxMinor(int taxableMinor, int rateBps) {
  if (taxableMinor < 0 || rateBps < 0 || rateBps > 100000) {
    throw ArgumentError('Tax rate or amount is invalid.');
  }
  final tax =
      (BigInt.from(taxableMinor) * BigInt.from(rateBps) + BigInt.from(5000)) ~/
      BigInt.from(10000);
  if (tax > BigInt.from(_maxSafeInteger)) {
    throw ArgumentError('Tax exceeds supported precision.');
  }
  return tax.toInt();
}

int transactionConvertMinor(int amountMinor, int exchangeRateMicros) {
  if (amountMinor < 0 || exchangeRateMicros < 1) {
    throw ArgumentError('Exchange rate or amount is invalid.');
  }
  final converted =
      (BigInt.from(amountMinor) * BigInt.from(exchangeRateMicros) +
          BigInt.from(500000)) ~/
      BigInt.from(1000000);
  if (converted > BigInt.from(_maxSafeInteger)) {
    throw ArgumentError('Converted amount exceeds supported precision.');
  }
  return converted.toInt();
}

List<int> allocateTransactionCost(int amountMinor, List<int> bases) {
  if (amountMinor < 0 || bases.any((value) => value < 0)) {
    throw ArgumentError('Additional costs are invalid.');
  }
  final totalBasis = bases.fold<BigInt>(
    BigInt.zero,
    (sum, value) => sum + BigInt.from(value),
  );
  if (bases.isEmpty || amountMinor == 0 || totalBasis == BigInt.zero) {
    return List<int>.filled(bases.length, 0);
  }
  var assigned = 0;
  return [
    for (var index = 0; index < bases.length; index++)
      if (index == bases.length - 1)
        amountMinor - assigned
      else
        (() {
          final amount =
              (BigInt.from(amountMinor) * BigInt.from(bases[index])) ~/
              totalBasis;
          final value = amount.toInt();
          assigned += value;
          return value;
        })(),
  ];
}

int transactionWeightedAverageCost(
  int oldQuantity,
  int oldAverageCostMinor,
  int addedQuantity,
  int addedUnitCostMinor,
) {
  final quantity = BigInt.from(oldQuantity) + BigInt.from(addedQuantity);
  if (oldQuantity < 0 ||
      oldAverageCostMinor < 0 ||
      addedQuantity < 0 ||
      addedUnitCostMinor < 0 ||
      quantity > BigInt.from(_maxSafeInteger)) {
    throw ArgumentError('Stock cost or quantity is invalid.');
  }
  if (quantity == BigInt.zero) return 0;
  final weighted =
      BigInt.from(oldQuantity) * BigInt.from(oldAverageCostMinor) +
      BigInt.from(addedQuantity) * BigInt.from(addedUnitCostMinor);
  final average = (weighted + quantity ~/ BigInt.two) ~/ quantity;
  if (average > BigInt.from(_maxSafeInteger)) {
    throw ArgumentError('Average inventory cost exceeds supported precision.');
  }
  return average.toInt();
}

int transactionSumMinor(Iterable<int> values, String label) {
  final sum = values.fold<BigInt>(
    BigInt.zero,
    (total, value) => total + BigInt.from(value),
  );
  if (sum < BigInt.zero || sum > BigInt.from(_maxSafeInteger)) {
    throw ArgumentError('$label exceeds supported precision.');
  }
  return sum.toInt();
}
