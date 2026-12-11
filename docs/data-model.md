# Phase 1 data architecture

Cloud Firestore is the authoritative database. The client never writes stock,
payment, or role records directly. Each critical workflow added in later phases
will use an authenticated Cloud Function and a Firestore transaction. Currency
amounts will use integer minor units (and a recorded currency and exchange rate)
to avoid binary floating point errors.

## Collections

| Collection | Key fields | Owner |
| --- | --- | --- |
| `users/{uid}` | email, displayName, role, active, updatedAt | Admin SDK |
| `roles/{role}` | permissions | Admin SDK, future phase |
| `products/{id}` | name, category, prices, hasProductImage, active | Client master data |
| `product_images/{productId}` | compressed JPEG base64 data, audit metadata | Client master data |
| `categories/{id}` | name, parentId | Future product service |
| `suppliers/{id}` | company, contact, currency | Future purchasing service |
| `customers/{id}` | name, contact, terms | Future sales service |
| `purchase_orders/{id}` | number, supplierId, status, currency, exchangeRate, totals | Future purchasing service |
| `shipments/{id}` | purchaseOrderIds, tracking, status, costs | Future import service |
| `goods_receipts/{id}` | purchaseOrderId, lines, idempotencyKey, confirmedAt | Future receiving service |
| `warehouses/{id}` | name, location | Future inventory service |
| `inventory_balances/{warehouseId_productId}` | onHand, reserved, averageCostMinor | Future inventory service |
| `stock_movements/{id}` | productId, warehouseId, delta, before, after, source | Future inventory service |
| `sales_invoices/{id}` | number, customerId, status, lines, totals | Future sales service |
| `customer_payments/{id}` | invoiceId, amountMinor, currency | Future payment service |
| `supplier_payments/{id}` | purchaseOrderId, amountMinor, currency | Future payment service |
| `expenses/{id}` | category, amountMinor, costAllocationId | Future expense service |
| `notifications/{id}` | kind, targetUid, readAt | Future notification service |
| `settings/{id}` | business profile, currencies, numbering | Future settings service |
| `exchange_rates/{id}` | base, quote, rate, effectiveAt | Future finance service |
| `audit_logs/{id}` | actorUid, action, targetUid, at | Server only |

Line items live as arrays in their parent purchase order or invoice snapshot so
historical prices and descriptions remain stable. If document size or query needs
grow, the later feature can move them to subcollections without changing the
stock transaction contract. Related IDs are explicit. Monetary snapshots always
include currency, exchange rate, and integer minor units.

## Integrity boundaries

- A purchase order draft has no inventory effect.
- Goods receipt confirmation and invoice confirmation use unique idempotency
  keys, transaction reads, and a single atomic stock movement plus balance write.
- Payments are immutable records; balances are derived or updated in the same
  transaction as the payment.
- Cancelled confirmed documents use reversal movements and keep their history.
- Roles come from Firebase Auth custom claims. Firestore user documents are
  display metadata, not an authority source.
- Client access to future business collections is denied until each phase ships
  matching rules and server operations.
