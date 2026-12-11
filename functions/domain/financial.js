export function convertMinor(amountMinor, exchangeRateMicros) {
  const converted = (BigInt(amountMinor) * BigInt(exchangeRateMicros) + 500_000n) / 1_000_000n;
  if (converted > BigInt(Number.MAX_SAFE_INTEGER)) {
    throw new RangeError('Converted amount exceeds supported precision.');
  }
  return Number(converted);
}

export function allocateByBasis(total, lines) {
  if (!Number.isSafeInteger(total) || total < 0) throw new RangeError('Total must be a non-negative integer.');
  const basisTotal = lines.reduce((sum, line) => {
    if (!Number.isSafeInteger(line.basis) || line.basis < 0) throw new RangeError('Allocation basis must be a non-negative integer.');
    return sum + BigInt(line.basis);
  }, 0n);
  if (lines.length === 0) return [];
  if (total === 0 || basisTotal === 0n) return lines.map(() => 0);
  let assigned = 0;
  return lines.map((line, index) => {
    const amount = index === lines.length - 1
      ? total - assigned
      : Number(BigInt(total) * BigInt(line.basis) / basisTotal);
    assigned += amount;
    return amount;
  });
}

export function calculateLineTotal(quantity, unitPriceMinor, discountMinor = 0, taxMinor = 0) {
  if (![quantity, unitPriceMinor, discountMinor, taxMinor].every(Number.isSafeInteger)
      || quantity < 0 || unitPriceMinor < 0 || discountMinor < 0 || taxMinor < 0) {
    throw new RangeError('Line values must be non-negative whole numbers.');
  }
  const subtotalMinor = quantity * unitPriceMinor;
  if (!Number.isSafeInteger(subtotalMinor) || discountMinor > subtotalMinor) {
    throw new RangeError('Line total exceeds supported precision or discount exceeds its subtotal.');
  }
  const totalMinor = subtotalMinor - discountMinor + taxMinor;
  if (!Number.isSafeInteger(totalMinor)) throw new RangeError('Line total exceeds supported precision.');
  return { subtotalMinor, totalMinor };
}

export function calculateTaxMinor(taxableMinor, rateBps) {
  if (!Number.isSafeInteger(taxableMinor) || taxableMinor < 0
      || !Number.isSafeInteger(rateBps) || rateBps < 0 || rateBps > 100_000) {
    throw new RangeError('Tax base and rate are invalid.');
  }
  const taxMinor = Number((BigInt(taxableMinor) * BigInt(rateBps) + 5_000n) / 10_000n);
  if (!Number.isSafeInteger(taxMinor)) throw new RangeError('Tax exceeds supported precision.');
  return taxMinor;
}

export function weightedAverageCost(oldQuantity, oldAverageCost, receivedQuantity, receivedUnitCost) {
  for (const value of [oldQuantity, oldAverageCost, receivedQuantity, receivedUnitCost]) {
    if (!Number.isSafeInteger(value) || value < 0) throw new RangeError('Cost and quantity must be non-negative integers.');
  }
  const quantity = BigInt(oldQuantity) + BigInt(receivedQuantity);
  if (quantity > BigInt(Number.MAX_SAFE_INTEGER)) throw new RangeError('Quantity exceeds supported precision.');
  if (quantity === 0n) return { quantity: 0, averageCostMinor: 0 };
  const weighted = BigInt(oldQuantity) * BigInt(oldAverageCost)
    + BigInt(receivedQuantity) * BigInt(receivedUnitCost);
  const averageCostMinor = Number((weighted + quantity / 2n) / quantity);
  if (!Number.isSafeInteger(averageCostMinor)) throw new RangeError('Average cost exceeds supported precision.');
  return { quantity: Number(quantity), averageCostMinor };
}
