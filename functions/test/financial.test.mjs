import test from 'node:test';
import assert from 'node:assert/strict';
import { allocateByBasis, calculateLineTotal, calculateTaxMinor, convertMinor, weightedAverageCost } from '../domain/financial.js';

test('purchase and invoice lines retain integer minor-unit precision', () => {
  assert.deepEqual(calculateLineTotal(3, 199, 50, 20), {
    subtotalMinor: 597,
    totalMinor: 567,
  });
  assert.throws(() => calculateLineTotal(1, 100, 101, 0), /discount exceeds/);
  assert.throws(() => calculateLineTotal(1.5, 100, 0, 0), /whole numbers/);
});

test('import costs allocate without losing a minor unit', () => {
  const allocated = allocateByBasis(101, [{ basis: 1 }, { basis: 1 }, { basis: 1 }]);
  assert.deepEqual(allocated, [33, 33, 35]);
  assert.equal(allocated.reduce((sum, amount) => sum + amount, 0), 101);
  assert.deepEqual(allocateByBasis(0, [{ basis: 10 }]), [0]);
});

test('tax rates calculate exact minor units with half-up rounding', () => {
  assert.equal(calculateTaxMinor(10_000, 1_100), 1_100);
  assert.equal(calculateTaxMinor(1, 5_000), 1);
  assert.equal(calculateTaxMinor(1, 4_999), 0);
  assert.throws(() => calculateTaxMinor(100, 100_001), /invalid/);
});

test('currency conversion uses the recorded exchange rate and rounds half up', () => {
  assert.equal(convertMinor(1000, 1_500_000), 1500);
  assert.equal(convertMinor(1, 500_000), 1);
  assert.equal(convertMinor(1, 499_999), 0);
});

test('weighted average costing handles partial receipts and preserves precision', () => {
  assert.deepEqual(weightedAverageCost(10, 100, 5, 160), {
    quantity: 15,
    averageCostMinor: 120,
  });
  assert.deepEqual(weightedAverageCost(0, 0, 4, 250), {
    quantity: 4,
    averageCostMinor: 250,
  });
});
