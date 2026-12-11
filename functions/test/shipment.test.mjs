import test from 'node:test';
import assert from 'node:assert/strict';
import {
  applyShipmentReceipt,
  hasUnresolvedShipmentAllocation,
  pendingShipmentQuantity,
} from '../domain/shipment.js';

test('partial shipment receipts reserve only their unreconciled allocation', () => {
  const first = { quantity: 8, acceptedQty: 0, damagedQty: 0, missingQty: 0 };
  const result = applyShipmentReceipt(first, {
    acceptedQty: 3,
    damagedQty: 1,
    missingQty: 0,
  });
  assert.equal(result.ok, true);
  assert.equal(result.pending, 4);
  assert.deepEqual(result.allocation, {
    quantity: 8,
    acceptedQty: 3,
    damagedQty: 1,
    missingQty: 0,
  });
  assert.equal(pendingShipmentQuantity(result.allocation), 4);
});

test('missing units reconcile a shipment allocation without adding stock', () => {
  const result = applyShipmentReceipt(
    { quantity: 5, acceptedQty: 2, damagedQty: 0, missingQty: 0 },
    { acceptedQty: 0, damagedQty: 0, missingQty: 3 },
  );
  assert.equal(result.ok, true);
  assert.equal(result.pending, 0);
  assert.equal(result.allocation.missingQty, 3);
  assert.equal(hasUnresolvedShipmentAllocation({ order: { item: result.allocation } }), false);
});

test('shipment allocations reject over-receipts and block premature completion', () => {
  const allocation = { quantity: 4, acceptedQty: 3, damagedQty: 0, missingQty: 0 };
  assert.deepEqual(
    applyShipmentReceipt(allocation, {
      acceptedQty: 2,
      damagedQty: 0,
      missingQty: 0,
    }),
    { ok: false, pending: 1 },
  );
  assert.equal(hasUnresolvedShipmentAllocation({ order: { item: allocation } }), true);
});
