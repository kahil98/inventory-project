# Implementation status

This status describes code present in the repository. It does not indicate a
live Firebase deployment or a production certification.

## Delivered

- **Foundation:** Flutter Material 3 shell, GoRouter, Riverpod, Firebase Auth,
  password reset, App Check initialization, role claims, bootstrap script, and
  closed-by-default Firestore and Storage policies. Firestore persistent cache
  is explicitly enabled (including multi-tab web cache), with a connection
  indicator in the application shell.
- **Catalog and inventory:** products, categories, suppliers, customers,
  archive instead of hard delete, live stock balances, stock operations,
  reservations, movement history screen and stock movement PDF/Excel exports,
  one compressed product image per product saved in Firestore, supplier/customer
  document uploads with in-app sharing, plus purchase-order, invoice, payment-proof,
  goods-receipt, and expense attachments with in-app sharing, and PDF/Excel
  exports for product/category/supplier/customer directories.
- **Purchasing and receiving:** simple purchase entry with supplier, products,
  quantities, and unit prices; currency follows the supplier settings, stock
  updates when saved, and purchase totals use integer minor-unit calculations.
  Supplier payments, shipments with
  per-order/product quantity allocations and a recorded status timeline,
  partial goods receipt with documents and shipment-allocation validation on
  the backend, idempotency, weighted average cost, movement audit,
  unpaid draft editing, order duplication, and traceable supplier refunds.
- **Sales:** invoice drafts, manager price overrides, stock validation and
  deduction on confirmation, partial customer payments, cancellations with
  reversal movements, invoice duplication and due dates, customer refund from
  credit, customer statements with a running ledger for
  invoices/payments/cancellations/refunds, invoice PDF/Excel exports, and
  customer payment receipt PDFs.
- **Supplier balances:** optional supplier payment due date on purchase orders,
  overdue aging buckets in supplier statements, and PDF/Excel aging exports.
- **Expenses and reports:** immutable idempotent expense entries, explicit
  landed-cost exclusion marker, date-filtered live summaries, inventory and
  financial PDF/Excel exports, customer/supplier payment-history PDF/Excel
  exports, and basic monthly sales/purchase/profit charts.
- **Administration:** business profile, default currency/payment terms,
  manually maintained exchange rates to USD, default tax rate with per-line
  overrides, global low-stock threshold, configurable invoice and
  purchase-order prefixes, business logo upload with PDF integration, and
  warehouse create/edit/archive screens. Settings and warehouse writes are
  callable-only and audited.
- **Advanced operations:** camera barcode scanning in purchase, sales, goods
  receiving, and stock operations; in-app low-stock/out-of-stock alerts tied
  to product/system thresholds; scheduled overdue-invoice and shipment-date
  alerts; shipment arrival alerts, allocation and status history views,
  supplier payment voucher PDFs, individual purchase order PDF/Excel
  exports, product Code 128 barcode-label PDF printing, and saved English/Arabic
  locale with Arabic RTL direction and translated navigation labels. FCM push
  delivery targets role-scoped devices for low stock, overdue invoices, and
  shipment date/arrival alerts.
- **Security:** role-based read rules and callable-only writes for financial
  and inventory transactions. Firestore and Storage role policies are checked
  by their emulator tests.

## Still to implement

- Additional report exports and complete report coverage for inventory aging,
  stock history, cash flow, and landed-cost analysis. Current reports include
  monthly sales, purchases, profit, customer/supplier/category breakdowns, and
  receivable/payable summaries.
- Server-side aggregation and pagination for large datasets. Current views
  stream complete collections and are intended for smaller business datasets.
- Full Arabic page/dialog translation, Arabic-compatible PDF fonts, and an RTL
  visual review. The shell direction and navigation labels are translated.
- Conflict resolution guidance for competing edits. Firestore caches reads and
  synchronizes supported offline writes; security-sensitive callable workflows
  still require an active connection.
- End-to-end tests for callable workflows, concurrency, and configured Firebase
  projects.

## Deployment prerequisites

The checked-in Firebase configuration is a placeholder. Create and register a
Firebase project for Android, iOS, and web, generate
`lib/core/config/firebase_options.dart` with FlutterFire, set the matching
`FIREBASE_PROJECT_ID` build define, configure App Check providers, and deploy
Firestore rules, indexes, Storage rules, and Cloud Functions. No credentials
are included in this repository.

For push delivery, configure an APNs authentication key for iOS and a Web Push
VAPID public key for browsers. The browser app must be served over HTTPS/Firebase
Hosting. The iOS Xcode target also needs Push Notifications and Background Modes
capabilities enabled.

Before real use, run the rules test against the Firestore emulator, validate a
configured development project with one test account for each role, and
configure managed backups plus a tested restore procedure.
