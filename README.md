# Inventory ERP

Flutter and Firebase application for inventory, purchasing, shipments, goods
receiving, sales, payments, expenses, customer and supplier statements, and reporting.
Business-critical stock and payment changes run through App Check protected
Cloud Functions; Firestore rules deny direct client writes to transaction
records. Firebase connection details remain business-owner supplied.

## Implemented workflows

- Email/password authentication, password reset, administrator role assignment,
  responsive navigation, and light/dark themes.
- Business profile, default currency and payment terms, manually maintained
  currency-to-USD exchange rates, low-stock threshold, and warehouse settings.
- Products, categories, suppliers, customers, archival, live inventory, and
  catalog list PDF/Excel exports. One compressed product photo is stored in a
  separate Firestore document; supplier, customer, purchase-order, and invoice
  attachments use Firebase Storage with role-based rules. Payment proofs and
  goods-receipt documents are also saved and can be opened from their related
  records. Expenses accept supporting documents, and receipt records can be
  linked to an arrived shipment.
- Purchase order drafts, supplier payments, shipment tracking, partial receipt,
  stock movements, transfers, reservations, weighted average stock cost, unpaid
  draft editing, order duplication, and supplier refunds.
- Sales invoice drafts, stock validation and deduction on confirmation, partial
  customer payments, invoice cancellation with stock reversal, and customer
  statements.
- Live inventory and financial reports, date filters, expense records, and
  inventory, financial summary, and customer statement PDF/Excel exports.
- Camera barcode scanning in purchase, sales, goods receiving, and stock
  operations, plus in-app low-stock,
  out-of-stock, overdue-invoice, delayed-shipment, and arrival alerts.
- Role-targeted Firebase Cloud Messaging delivery for operational alerts, with
  secure device registration and stale-registration cleanup.
- Product barcode labels can be generated as compact Code 128 PDF labels.
- Searchable stock movement history with PDF/Excel export, invoice duplication,
  and invoice due dates.
- PDF and Excel exports for individual sales invoices and purchase orders, with
  business contact details, line items, totals, and balances.
- PDF receipts for customer payments and supplier payment vouchers.
- Administrator-configurable invoice and purchase-order prefixes.
- A configured default tax rate for new invoice and purchase-order lines, with
  per-line tax amount overrides.
- Administrator-uploaded business logo displayed in generated PDFs.
- Date-filtered customer and supplier payment-history PDF/Excel exports.
- Date-filtered product purchase-history PDF/Excel exports.
- Supplier payable aging based on saved purchase-order due dates, with PDF/Excel
  exports.
- English and Arabic language selection, Flutter Arabic locale/RTL behavior,
  and Arabic translations for the main navigation.

See [implementation status](docs/implementation-status.md) for remaining work
and the configuration required before production use.

## Requirements

- Flutter 3.50.2 or a compatible stable release and Dart 3.14.2+
- Node.js 22 and Firebase CLI for Cloud Functions
- A Firebase project with Authentication, Cloud Firestore, Storage, Functions,
  Cloud Messaging, and App Check enabled
- Android SDK for Android builds; macOS with Xcode for iOS builds

## Connect your Firebase project

1. This checkout is connected to Firebase project `inventory-project-9e0a4`.
   Its Firestore database is in `europe-west1` (Belgium); the Storage bucket is
   intended for the same region. A database or bucket's region cannot be
   changed after creation. Email/Password sign-in is enabled. Add your web host
   to Authentication's authorized domains.
2. Register Android, iOS, and web apps. Replace the template Android application
   ID and iOS bundle ID with your business IDs before registering them.
3. Install FlutterFire CLI, then run:

   ```sh
   dart pub global activate flutterfire_cli
   flutterfire configure --project=YOUR_PROJECT_ID --out=lib/core/config/firebase_options.dart
   ```

   The generated file replaces the checked-in setup placeholder. The
   `FIREBASE_PROJECT_ID` build define enables initialization; it must match the
   configured project. For local web development, run
   `flutter run -d web-server --web-hostname 127.0.0.1 --web-port 5173
   --dart-define=FIREBASE_PROJECT_ID=inventory-project-9e0a4
   --dart-define=APP_CHECK_DEBUG=true`. For production web, register a reCAPTCHA v3 key for App
   Check and supply `APP_CHECK_WEB_SITE_KEY`. For local development, use
   `APP_CHECK_DEBUG=true` to select the debug provider on web, Android, and iOS;
   register the generated debug token in Firebase Console before making
   App-Check-protected requests. For production Android, register Play Integrity;
   for iOS, register App Attest and DeviceCheck for fallback.
   For browser push, also create a Web Push certificate in Firebase Console and
   pass its public VAPID key as `FIREBASE_WEB_VAPID_KEY`. Browser push requires
   HTTPS/Firebase Hosting; the service worker loads the Hosting project's
   Firebase configuration from its reserved runtime URL.
4. This checkout already targets `inventory-project-9e0a4`. Its default
   Firestore database is in `europe-west1` with deletion protection enabled,
   and its Firestore rules and indexes are deployed. Cloud Functions and a new
   Cloud Storage default bucket require the Blaze pay-as-you-go plan. To finish
   those services, link a billing account, create the Storage bucket in
   `europe-west1`, then run:

   ```sh
   cd functions && npm ci && cd ..
   firebase deploy --only storage,functions
   ```

5. Create an initial email/password account in Firebase Authentication. Set
   `GOOGLE_APPLICATION_CREDENTIALS` to the path of a service account JSON file
   with Auth and Firestore admin privileges. Then run:

   ```sh
   cd functions
   node scripts/bootstrap-admin.mjs admin@example.com
   ```

   Keep the service account JSON outside the repository. Sign out and back in
   after the claim is assigned. Administrators can then change roles for
   existing Auth accounts in the Users screen. Account creation is currently
   done in Firebase Console.

6. Start the app with build defines:

   ```sh
   flutter run -d chrome --dart-define=FIREBASE_PROJECT_ID=YOUR_PROJECT_ID --dart-define=APP_CHECK_DEBUG=true
   ```

   For mobile, omit the web site key. Without `FIREBASE_PROJECT_ID`, the app
   builds and shows a setup screen. No Firebase credentials are fabricated.
   Add `--dart-define=FIREBASE_WEB_VAPID_KEY=YOUR_PUBLIC_VAPID_KEY` to web run
   and build commands when browser push is enabled.

   To publish the web app after configuration:

   ```sh
   flutter build web --dart-define=FIREBASE_PROJECT_ID=YOUR_PROJECT_ID --dart-define=APP_CHECK_WEB_SITE_KEY=YOUR_RECAPTCHA_SITE_KEY
   firebase deploy --only hosting
   ```

   Mobile store releases also require your own package IDs, signing setup,
   Firebase app registration, and platform release checks.
   For iOS push, enable Push Notifications and Background Modes in Xcode and
   upload an APNs authentication key to Firebase. On Android 13 and newer, the
   app requests notification permission at sign-in.

## Validate

```sh
flutter analyze
flutter test
flutter build web
cd functions && npm run lint
cd functions && npm test
cd functions && FIRESTORE_EMULATOR_HOST=127.0.0.1:8080 node test/rules.test.mjs
cd functions && FIREBASE_STORAGE_EMULATOR_HOST=127.0.0.1:9199 npm run test:storage
```

The Firestore and Storage rules tests require their respective emulators to be
running. Start them with `firebase emulators:start --only firestore,storage`
before running the rules test commands.

Android builds require the Android SDK. iOS builds require macOS/Xcode. A live
authentication and rules smoke test requires your Firebase project.

## Security and data

- Roles are Firebase Auth custom claims. Users cannot grant themselves roles.
- Only the administrator callable function changes roles, and it requires
  Firebase App Check. The initial administrator is bootstrapped by Admin SDK.
- Firestore reads are role-scoped. Master data has narrow client write rules;
  financial and stock transaction writes are restricted to callable functions.
- Storage uploads are restricted by role, file type, and size for business
  logos, supplier, customer, purchase-order, and invoice
  attachments, payment proofs, expense documents, and receipt documents.
- Cloud Firestore remains the source of truth. See [data model](docs/data-model.md)
  for future collection and integrity boundaries.
- Enable Firebase managed Firestore backups or scheduled exports to a separate
  Cloud Storage bucket, set retention and recovery access, and test a restore
  before real business data is entered. Keep service account credentials and
  exports outside this repository.

## Remaining work

Before real use, configure and smoke-test a Firebase project. Remaining product
work includes complete Arabic translation of pages and dialogs, an Arabic-capable
PDF font and full RTL review, conflict resolution for competing edits, broader
report exports, server-side aggregation and pagination, and callable/concurrency
integration coverage. Several export types from the original brief remain
outstanding. Current reports are based on client-loaded records and are intended
for small to medium datasets; large deployments need paginated or
server-aggregated report endpoints.
