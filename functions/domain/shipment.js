function safeQuantity(value, label) {
  const quantity = value ?? 0;
  if (!Number.isSafeInteger(quantity) || quantity < 0) {
    throw new RangeError(`${label} must be a non-negative whole number.`);
  }
  return quantity;
}

export function pendingShipmentQuantity(allocation) {
  const quantity = safeQuantity(allocation.quantity, 'Allocated quantity');
  const accepted = safeQuantity(allocation.acceptedQty, 'Accepted quantity');
  const damaged = safeQuantity(allocation.damagedQty, 'Damaged quantity');
  const missing = safeQuantity(allocation.missingQty, 'Missing quantity');
  if (accepted + damaged + missing > quantity) {
    throw new RangeError('Reconciled shipment quantities exceed the allocation.');
  }
  return quantity - accepted - damaged - missing;
}

export function applyShipmentReceipt(allocation, receipt) {
  const pending = pendingShipmentQuantity(allocation);
  const acceptedQty = safeQuantity(receipt.acceptedQty, 'Accepted quantity');
  const damagedQty = safeQuantity(receipt.damagedQty, 'Damaged quantity');
  const missingQty = safeQuantity(receipt.missingQty, 'Missing quantity');
  const requested = acceptedQty + damagedQty + missingQty;
  if (!Number.isSafeInteger(requested) || requested > pending) {
    return { ok: false, pending };
  }
  return {
    ok: true,
    pending: pending - requested,
    allocation: {
      ...allocation,
      acceptedQty: (allocation.acceptedQty ?? 0) + acceptedQty,
      damagedQty: (allocation.damagedQty ?? 0) + damagedQty,
      missingQty: (allocation.missingQty ?? 0) + missingQty,
    },
  };
}

export function hasUnresolvedShipmentAllocation(allocationsByOrder) {
  return Object.values(allocationsByOrder ?? {}).some((items) =>
    Object.values(items ?? {}).some((allocation) => pendingShipmentQuantity(allocation) > 0));
}
