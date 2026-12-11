import { initializeApp } from 'firebase-admin/app';
import { getAuth } from 'firebase-admin/auth';
import { getMessaging } from 'firebase-admin/messaging';
import { FieldValue, Timestamp, getFirestore } from 'firebase-admin/firestore';
import { createHash } from 'node:crypto';
import { setGlobalOptions } from 'firebase-functions/v2';
import { HttpsError, onCall } from 'firebase-functions/v2/https';
import { onDocumentWritten } from 'firebase-functions/v2/firestore';
import { onSchedule } from 'firebase-functions/v2/scheduler';
import {
  allocateByBasis as allocateByBasisRaw,
  calculateLineTotal,
  calculateTaxMinor,
  convertMinor as convertMinorRaw,
  weightedAverageCost as weightedAverageCostRaw,
} from './domain/financial.js';
import {
  applyShipmentReceipt,
  hasUnresolvedShipmentAllocation,
  pendingShipmentQuantity,
} from './domain/shipment.js';

initializeApp();
setGlobalOptions({ region: 'europe-west1' });

const roles = new Set([
  'administrator', 'manager', 'warehouse', 'sales', 'accountant',
]);

export const setUserRole = onCall({ enforceAppCheck: true }, async (request) => {
  if (request.auth?.token.role !== 'administrator') {
    throw new HttpsError('permission-denied', 'Administrator access required.');
  }

  const { uid, email, role } = request.data ?? {};
  const hasUid = typeof uid === 'string' && uid.length > 0;
  const hasEmail = typeof email === 'string' && /^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(email);
  if ((!hasUid && !hasEmail) || !roles.has(role)) {
    throw new HttpsError('invalid-argument', 'Provide a valid user ID or email and role.');
  }

  const auth = getAuth();
  let user;
  try {
    user = hasUid ? await auth.getUser(uid) : await auth.getUserByEmail(email);
  } catch {
    throw new HttpsError('not-found', 'User does not exist.');
  }
  if (user.uid === request.auth.uid && role !== 'administrator') {
    throw new HttpsError('failed-precondition', 'You cannot remove your own administrator role.');
  }

  await auth.setCustomUserClaims(user.uid, { ...user.customClaims, role });
  await getFirestore().collection('users').doc(user.uid).set({
    email: user.email ?? null,
    displayName: user.displayName ?? null,
    role,
    active: !user.disabled,
    updatedAt: FieldValue.serverTimestamp(),
  }, { merge: true });
  await getFirestore().collection('audit_logs').add({
    action: 'user.role_changed',
    actorUid: request.auth.uid,
    targetUid: user.uid,
    role,
    at: FieldValue.serverTimestamp(),
  });
  const db = getFirestore();
  const deviceTokens = await db.collection('push_devices')
    .where('uid', '==', user.uid).get();
  if (!deviceTokens.empty) {
    const batch = db.batch();
    for (const device of deviceTokens.docs) {
      if (user.disabled) batch.delete(device.ref);
      else batch.update(device.ref, { role, updatedAt: FieldValue.serverTimestamp() });
    }
    await batch.commit();
  }
  return { uid: user.uid, role };
});

function auditMasterData(collection) {
  return onDocumentWritten(`${collection}/{recordId}`, async (event) => {
    const before = event.data?.before;
    const after = event.data?.after;
    const record = after?.exists ? after.data() : before?.data();
    if (!record) return;
    await getFirestore().collection('audit_logs').add({
      action: `${collection}.${!after?.exists ? 'deleted' : !before?.exists ? 'created' : 'updated'}`,
      actorUid: record.updatedBy ?? record.createdBy ?? 'unknown',
      recordId: event.params.recordId,
      collection,
      at: FieldValue.serverTimestamp(),
    });
  });
}

export const auditProductChanges = auditMasterData('products');
export const auditCategoryChanges = auditMasterData('categories');
export const auditSupplierChanges = auditMasterData('suppliers');
export const auditCustomerChanges = auditMasterData('customers');
export const auditPurchaseOrderChanges = auditMasterData('purchase_orders');
export const auditShipmentChanges = auditMasterData('shipments');
export const auditGoodsReceiptChanges = auditMasterData('goods_receipts');
export const auditSupplierPaymentChanges = auditMasterData('supplier_payments');
export const auditStockMovementChanges = auditMasterData('stock_movements');
export const auditStockOperationChanges = auditMasterData('stock_operations');
export const auditInvoiceChanges = auditMasterData('sales_invoices');
export const auditCustomerPaymentChanges = auditMasterData('customer_payments');
export const auditCustomerRefundChanges = auditMasterData('customer_refunds');
export const auditExpenseChanges = auditMasterData('expenses');
export const auditSettingsChanges = auditMasterData('settings');
export const auditWarehouseChanges = auditMasterData('warehouses');

export const registerPushDevice = callable([...roles], async (request) => {
  const registrationId = text(request.data?.registrationId, 'Push registration ID', 5000);
  const role = request.auth.token.role;
  const registrationRef = getFirestore().collection('push_devices').doc(
    createHash('sha256').update(registrationId).digest('hex'),
  );
  await registrationRef.set({
    registrationId,
    uid: request.auth.uid,
    role,
    active: true,
    updatedAt: FieldValue.serverTimestamp(),
    createdAt: FieldValue.serverTimestamp(),
  }, { merge: true });
  return { registered: true };
});

export const unregisterPushDevice = callable([...roles], async (request) => {
  const registrationId = text(request.data?.registrationId, 'Push registration ID', 5000);
  const registrationRef = getFirestore().collection('push_devices').doc(
    createHash('sha256').update(registrationId).digest('hex'),
  );
  const snapshot = await registrationRef.get();
  if (snapshot.exists && snapshot.data().uid !== request.auth.uid) {
    throw new HttpsError('permission-denied', 'This registration belongs to another user.');
  }
  if (snapshot.exists) await registrationRef.delete();
  return { unregistered: true };
});

export const createStockLevelNotification = onDocumentWritten(
  'inventory_balances/{balanceId}',
  async (event) => {
    const after = event.data?.after;
    if (!after?.exists) return;
    const balance = after.data();
    if (typeof balance.productId !== 'string') return;
    const db = getFirestore();
    const [productSnapshot, settingsSnapshot] = await Promise.all([
      db.collection('products').doc(balance.productId).get(),
      db.collection('settings').doc('business_profile').get(),
    ]);
    if (!productSnapshot.exists || productSnapshot.data().active === false) return;
    const product = productSnapshot.data();
    const productMinimum = Number.isSafeInteger(product.minimumStock) ? product.minimumStock : 0;
    const configuredMinimum = Number.isSafeInteger(settingsSnapshot.data()?.lowStockThreshold)
      ? settingsSnapshot.data().lowStockThreshold : 0;
    const minimum = productMinimum > 0 ? productMinimum : configuredMinimum;
    const previous = event.data?.before?.exists ? event.data.before.data() : null;
    const previousQuantity = Number.isSafeInteger(previous?.onHand) ? previous.onHand : 0;
    const currentQuantity = Number.isSafeInteger(balance.onHand) ? balance.onHand : 0;
    const type = currentQuantity <= 0 && (!previous || previousQuantity > 0)
      ? 'out_of_stock'
      : minimum > 0 && currentQuantity > 0 && currentQuantity <= minimum &&
          (!previous || previousQuantity > minimum)
        ? 'low_stock' : null;
    if (!type) return;
    const today = new Date().toISOString().slice(0, 10).replaceAll('-', '');
    const notificationId = `${type}_${event.params.balanceId}_${today}`;
    const notificationRef = db.collection('notifications').doc(notificationId);
    await db.runTransaction(async (transaction) => {
      const prior = await transaction.get(notificationRef);
      if (prior.exists) return;
      transaction.create(notificationRef, {
        type, productId: balance.productId,
        productName: product.name ?? balance.productId,
        sku: product.sku ?? balance.productId,
        warehouseId: balance.warehouseId ?? 'default',
        onHand: currentQuantity, minimumStock: minimum,
        readBy: [], createdAt: FieldValue.serverTimestamp(),
      });
    });
  },
);

export const notifyShipmentArrival = onDocumentWritten(
  'shipments/{shipmentId}',
  async (event) => {
    const after = event.data?.after;
    if (!after?.exists || after.data().status !== 'Arrived' ||
        event.data?.before?.data()?.status === 'Arrived') return;
    const shipment = after.data();
    await createNotificationIfMissing(getFirestore(), `shipment_arrived_${event.params.shipmentId}`, {
      type: 'shipment_arrived', shipmentId: event.params.shipmentId,
      shippingCompany: shipment.shippingCompany ?? '',
      trackingNumber: shipment.trackingNumber ?? '',
      supplierName: shipment.supplierName ?? '',
      expectedArrivalDate: shipment.estimatedArrivalDate ?? null,
      readBy: [], createdAt: FieldValue.serverTimestamp(),
    });
  },
);

export const createOperationalNotifications = onSchedule(
  { schedule: 'every day 08:00', timeZone: 'Asia/Beirut' },
  async () => {
    const db = getFirestore();
    const now = new Date();
    const nowStamp = Timestamp.fromDate(now);
    const arrivalHorizon = Timestamp.fromDate(new Date(now.getTime() + 3 * 24 * 60 * 60 * 1000));
    const dayKey = new Intl.DateTimeFormat('en-CA', {
      timeZone: 'Asia/Beirut', year: 'numeric', month: '2-digit', day: '2-digit',
    }).format(now).replaceAll('-', '');
    const [invoiceSnapshot, shipmentSnapshot] = await Promise.all([
      db.collection('sales_invoices')
        .where('status', 'in', ['Unpaid', 'Partially Paid'])
        .where('dueDate', '<=', nowStamp)
        .get(),
      db.collection('shipments')
        .where('status', 'in', ['Preparing', 'Ready for Dispatch', 'Dispatched', 'In Transit', 'Customs Clearance'])
        .where('estimatedArrivalDate', '<=', arrivalHorizon)
        .get(),
    ]);
    const jobs = [];
    for (const document of invoiceSnapshot.docs) {
      const invoice = document.data();
      const dueDate = invoice.dueDate?.toDate?.() ?? null;
      if (!dueDate || dueDate.getTime() > now.getTime() || (invoice.remainingMinor ?? 0) <= 0) continue;
      jobs.push(createNotificationIfMissing(db, `overdue_invoice_${document.id}_${dayKey}`, {
        type: 'overdue_invoice', invoiceId: document.id,
        invoiceNumber: invoice.number ?? document.id,
        customerName: invoice.customerName ?? 'Customer',
        currency: invoice.currency ?? 'USD',
        remainingMinor: invoice.remainingMinor,
        dueDate: invoice.dueDate,
        readBy: [], createdAt: FieldValue.serverTimestamp(),
      }));
    }
    for (const document of shipmentSnapshot.docs) {
      const shipment = document.data();
      const expected = shipment.estimatedArrivalDate?.toDate?.() ?? null;
      if (!expected) continue;
      const delayed = expected.getTime() < now.getTime();
      const type = delayed ? 'delayed_shipment' : 'upcoming_shipment';
      jobs.push(createNotificationIfMissing(db, `${type}_${document.id}_${dayKey}`, {
        type, shipmentId: document.id,
        shippingCompany: shipment.shippingCompany ?? '',
        trackingNumber: shipment.trackingNumber ?? '',
        supplierName: shipment.supplierName ?? '',
        expectedArrivalDate: shipment.estimatedArrivalDate,
        readBy: [], createdAt: FieldValue.serverTimestamp(),
      }));
    }
    await Promise.all(jobs);
  },
);

const pushAudience = {
  low_stock: ['administrator', 'manager', 'warehouse'],
  out_of_stock: ['administrator', 'manager', 'warehouse'],
  overdue_invoice: ['administrator', 'manager', 'sales', 'accountant'],
  delayed_shipment: ['administrator', 'manager', 'warehouse', 'accountant'],
  upcoming_shipment: ['administrator', 'manager', 'warehouse', 'accountant'],
  shipment_arrived: ['administrator', 'manager', 'warehouse', 'accountant'],
};

export const deliverOperationalPush = onDocumentCreated(
  'notifications/{notificationId}',
  async (event) => {
    const notification = event.data?.data();
    const recipients = pushAudience[notification?.type];
    if (!notification || !recipients) return;
    const deviceSnapshot = await getFirestore().collection('push_devices')
      .where('active', '==', true).where('role', 'in', recipients).get();
    if (deviceSnapshot.empty) return;
    const { title, body } = pushCopy(notification);
    const data = Object.fromEntries(
      Object.entries({
        notificationId: event.params.notificationId,
        type: notification.type,
        productId: notification.productId,
        invoiceId: notification.invoiceId,
        shipmentId: notification.shipmentId,
      }).filter((entry) => typeof entry[1] === 'string'),
    );
    const devices = deviceSnapshot.docs;
    for (let start = 0; start < devices.length; start += 500) {
      const batch = devices.slice(start, start + 500);
      const response = await getMessaging().sendEachForMulticast({
        fids: batch.map((device) => device.data().registrationId),
        notification: { title, body },
        data,
        android: { priority: 'high' },
        webpush: { notification: { title, body } },
      });
      const stale = [];
      response.responses.forEach((result, index) => {
        if (!result.success && [
          'messaging/registration-token-not-registered',
          'messaging/invalid-registration-token',
          'messaging/installation-id-not-registered',
        ].includes(result.error?.code)) stale.push(batch[index].ref);
      });
      if (stale.length) {
        const writeBatch = getFirestore().batch();
        for (const ref of stale) writeBatch.delete(ref);
        await writeBatch.commit();
      }
    }
  },
);

function pushCopy(notification) {
  switch (notification.type) {
    case 'low_stock':
      return {
        title: 'Low stock',
        body: `${notification.sku ?? 'Product'} · ${notification.productName ?? ''}: ${notification.onHand ?? 0} on hand.`,
      };
    case 'out_of_stock':
      return {
        title: 'Out of stock',
        body: `${notification.sku ?? 'Product'} · ${notification.productName ?? ''} has no available stock.`,
      };
    case 'overdue_invoice':
      return {
        title: 'Overdue customer invoice',
        body: `${notification.invoiceNumber ?? 'Invoice'} · ${notification.customerName ?? 'Customer'} has an outstanding balance.`,
      };
    case 'delayed_shipment':
      return {
        title: 'Shipment is delayed',
        body: `${notification.supplierName ?? 'Supplier'} · ${notification.trackingNumber ?? 'Tracking unavailable'}.`,
      };
    case 'upcoming_shipment':
      return {
        title: 'Shipment arriving soon',
        body: `${notification.supplierName ?? 'Supplier'} · ${notification.trackingNumber ?? 'Tracking unavailable'}.`,
      };
    default:
      return {
        title: 'Shipment arrived',
        body: `${notification.supplierName ?? 'Supplier'} · ${notification.trackingNumber ?? 'Tracking unavailable'}.`,
      };
  }
}

async function createNotificationIfMissing(db, notificationId, data) {
  const ref = db.collection('notifications').doc(notificationId);
  await db.runTransaction(async (transaction) => {
    const existing = await transaction.get(ref);
    if (!existing.exists) transaction.create(ref, data);
  });
}

export const markNotificationRead = callable(
  ['administrator', 'manager', 'warehouse', 'accountant'],
  async (request) => {
    const notificationId = text(request.data?.notificationId, 'Notification ID', 180);
    const ref = getFirestore().collection('notifications').doc(notificationId);
    return getFirestore().runTransaction(async (transaction) => {
      const snapshot = await transaction.get(ref);
      if (!snapshot.exists) throw new HttpsError('not-found', 'Notification was not found.');
      transaction.update(ref, {
        readBy: FieldValue.arrayUnion(request.auth.uid),
        updatedAt: FieldValue.serverTimestamp(),
      });
      return { notificationId, read: true };
    });
  },
);

function callable(roles, handler) {
  return onCall({ enforceAppCheck: true }, async (request) => {
    const role = request.auth?.token.role;
    if (!request.auth || !roles.includes(role)) {
      throw new HttpsError('permission-denied', 'Your role cannot perform this operation.');
    }
    return handler(request);
  });
}

const purchasingRoles = ['administrator', 'manager'];
const receivingRoles = ['administrator', 'manager', 'warehouse'];
const paymentRoles = ['administrator', 'manager', 'accountant'];
const supportedCurrencies = new Set(['USD', 'CNY', 'EUR', 'LBP']);
const MAX_AMOUNT_MINOR = 1_000_000_000;
const MAX_QUANTITY = 1_000_000;

function integer(value, name, { min = 0, max = MAX_AMOUNT_MINOR } = {}) {
  if (!Number.isSafeInteger(value) || value < min || value > max) {
    throw new HttpsError('invalid-argument', `${name} is invalid.`);
  }
  return value;
}

function text(value, name, max = 500) {
  if (typeof value !== 'string' || value.trim().length === 0 || value.length > max) {
    throw new HttpsError('invalid-argument', `${name} is required.`);
  }
  return value.trim();
}

function optionalDate(value, name) {
  if (value == null || value === '') return null;
  if (typeof value !== 'string') {
    throw new HttpsError('invalid-argument', `${name} must be an ISO date string.`);
  }
  const date = new Date(value);
  if (!Number.isFinite(date.getTime())) {
    throw new HttpsError('invalid-argument', `${name} is invalid.`);
  }
  return date;
}

function idempotency(value, name) {
  const key = text(value, name, 100);
  if (!/^[A-Za-z0-9_-]{8,100}$/.test(key)) {
    throw new HttpsError('invalid-argument', `${name} format is invalid.`);
  }
  return key;
}

function convertMinor(amount, exchangeRateMicros) {
  try { return convertMinorRaw(amount, exchangeRateMicros); }
  catch { throw new HttpsError('invalid-argument', 'Converted amount exceeds the supported precision.'); }
}

function allocateByBasis(total, lines) {
  try { return allocateByBasisRaw(total, lines); }
  catch { throw new HttpsError('invalid-argument', 'Additional costs cannot be allocated safely.'); }
}

function weightedAverageCost(...values) {
  try { return weightedAverageCostRaw(...values); }
  catch { throw new HttpsError('failed-precondition', 'Weighted inventory cost exceeds supported precision.'); }
}

function sumMinor(values, name) {
  const total = values.reduce((sum, value) => sum + BigInt(value), 0n);
  if (total < 0n || total > BigInt(Number.MAX_SAFE_INTEGER)) {
    throw new HttpsError('invalid-argument', `${name} exceeds supported precision.`);
  }
  return Number(total);
}

export const createPurchaseOrder = callable(purchasingRoles, async (request) => {
  const input = request.data ?? {};
  const supplierId = text(input.supplierId, 'Supplier');
  const currency = text(input.currency, 'Currency', 3).toUpperCase();
  if (!supportedCurrencies.has(currency)) throw new HttpsError('invalid-argument', 'Currency is unsupported.');
  const exchangeRateMicros = integer(input.exchangeRateMicros, 'Exchange rate', { min: 1, max: 1_000_000_000 });
  const rawLines = input.items;
  if (!Array.isArray(rawLines) || rawLines.length === 0 || rawLines.length > 100) {
    throw new HttpsError('invalid-argument', 'Add between one and 100 order lines.');
  }
  const seenProducts = new Set();
  const parsedLines = rawLines.map((line) => {
    const productId = text(line.productId, 'Product');
    if (seenProducts.has(productId)) throw new HttpsError('invalid-argument', 'Each product can appear only once.');
    seenProducts.add(productId);
    const quantity = integer(line.quantity, 'Quantity', { min: 1, max: MAX_QUANTITY });
    const unitPriceMinor = integer(line.unitPriceMinor, 'Unit price');
    const discountMinor = integer(line.discountMinor ?? 0, 'Line discount');
    const taxMinor = line.taxMinor == null ? null : integer(line.taxMinor, 'Line tax');
    let lineTotal;
    try { lineTotal = calculateLineTotal(quantity, unitPriceMinor, discountMinor, taxMinor ?? 0); }
    catch (error) { throw new HttpsError('invalid-argument', error.message); }
    return { productId, quantity, unitPriceMinor, discountMinor, taxMinor,
      grossMinor: lineTotal.subtotalMinor, totalMinor: lineTotal.totalMinor };
  });
  const expenses = {
    shippingMinor: integer(input.shippingMinor ?? 0, 'Shipping'),
    insuranceMinor: integer(input.insuranceMinor ?? 0, 'Insurance'),
    customsMinor: integer(input.customsMinor ?? 0, 'Customs'),
    otherExpensesMinor: integer(input.otherExpensesMinor ?? 0, 'Other expenses'),
  };
  const notes = typeof input.notes === 'string' ? input.notes.slice(0, 4000) : '';
  const db = getFirestore();
  const supplierRef = db.collection('suppliers').doc(supplierId);
  const productRefs = parsedLines.map((line) => db.collection('products').doc(line.productId));
  const counterRef = db.collection('sequences').doc('purchase_orders');
  const settingsRef = db.collection('settings').doc('business_profile');
  const orderRef = db.collection('purchase_orders').doc();
  const now = new Date();
  const year = now.getUTCFullYear();
  return db.runTransaction(async (transaction) => {
    const supplierSnapshot = await transaction.get(supplierRef);
    const productSnapshots = [];
    for (const ref of productRefs) productSnapshots.push(await transaction.get(ref));
    const counterSnapshot = await transaction.get(counterRef);
    const settingsSnapshot = await transaction.get(settingsRef);
    if (!supplierSnapshot.exists || supplierSnapshot.data().active === false) {
      throw new HttpsError('not-found', 'Supplier is missing or archived.');
    }
    const defaultTaxRateBps = integer(
      settingsSnapshot.data()?.defaultTaxRateBps ?? 0,
      'Default tax rate',
      { max: 100_000 },
    );
    const lines = parsedLines.map((line, index) => {
      const product = productSnapshots[index];
      if (!product.exists || product.data().active === false) {
        throw new HttpsError('not-found', 'An order product is missing or archived.');
      }
      const taxMinor = line.taxMinor ?? calculateTaxMinor(
        line.grossMinor - line.discountMinor,
        defaultTaxRateBps,
      );
      const totalMinor = calculateLineTotal(
        line.quantity,
        line.unitPriceMinor,
        line.discountMinor,
        taxMinor,
      ).totalMinor;
      return {
        ...line, taxMinor, totalMinor,
        productName: product.data().name, sku: product.data().sku ?? product.id,
      };
    });
    const sequence = counterSnapshot.exists && counterSnapshot.data().year === year
      ? counterSnapshot.data().next : 1;
    const configuredPrefix = settingsSnapshot.data()?.purchaseOrderNumberPrefix;
    const prefix = typeof configuredPrefix === 'string' && /^[A-Z0-9_-]{1,12}$/.test(configuredPrefix)
      ? configuredPrefix : 'PO';
    const orderNumber = `${prefix}-${year}-${String(sequence).padStart(6, '0')}`;
    const subtotalMinor = sumMinor(lines.map((line) => line.grossMinor), 'Purchase subtotal');
    const discountMinor = sumMinor(lines.map((line) => line.discountMinor), 'Purchase discount');
    const taxMinor = sumMinor(lines.map((line) => line.taxMinor), 'Purchase tax');
    const additionalCostMinor = Object.values(expenses).reduce((sum, value) => sum + value, 0);
    const totalMinor = sumMinor([subtotalMinor - discountMinor, taxMinor, additionalCostMinor], 'Purchase total');
    const costs = allocateByBasis(additionalCostMinor, lines.map((line) => ({ basis: line.grossMinor })));
    const orderLines = lines.map((line, index) => ({
      productId: line.productId, productName: line.productName, sku: line.sku,
      quantity: line.quantity, receivedQty: 0, damagedQty: 0, missingQty: 0,
      unitPriceMinor: line.unitPriceMinor, discountMinor: line.discountMinor,
      taxMinor: line.taxMinor, totalMinor: line.totalMinor,
      allocatedImportCostMinor: costs[index],
      landedUnitCostBaseMinor: Math.round(convertMinor(
        line.totalMinor + costs[index], exchangeRateMicros,
      ) / line.quantity),
    }));
    const dueDate = input.expectedDeliveryDate
      ? new Date(input.expectedDeliveryDate) : null;
    if (dueDate && Number.isNaN(dueDate.getTime())) {
      throw new HttpsError('invalid-argument', 'Expected delivery date is invalid.');
    }
    const paymentDueDate = input.paymentDueDate
      ? new Date(input.paymentDueDate) : null;
    if (paymentDueDate && Number.isNaN(paymentDueDate.getTime())) {
      throw new HttpsError('invalid-argument', 'Supplier payment due date is invalid.');
    }
    transaction.set(counterRef, { year, next: sequence + 1 });
    transaction.create(orderRef, {
      number: orderNumber,
      supplierId,
      supplierName: supplierSnapshot.data().name,
      orderDate: FieldValue.serverTimestamp(),
      expectedDeliveryDate: dueDate,
      paymentDueDate,
      currency,
      exchangeRateMicros,
      baseCurrency: 'USD',
      paymentTerms: typeof input.paymentTerms === 'string' ? input.paymentTerms.slice(0, 300) : '',
      shippingMethod: typeof input.shippingMethod === 'string' ? input.shippingMethod.slice(0, 80) : '',
      trackingNumber: '',
      shippingCompany: '',
      status: 'Draft',
      items: orderLines,
      subtotalMinor,
      discountMinor,
      taxMinor,
      ...expenses,
      totalMinor,
      amountPaidMinor: 0,
      remainingMinor: totalMinor,
      shipmentIds: [],
      notes,
      createdBy: request.auth.uid,
      createdAt: FieldValue.serverTimestamp(),
      updatedAt: FieldValue.serverTimestamp(),
    });
    return { id: orderRef.id, number: orderNumber, totalMinor };
  });
});

export const updatePurchaseOrderDraft = callable(purchasingRoles, async (request) => {
  const input = request.data ?? {};
  const orderId = text(input.orderId, 'Purchase order', 180);
  const supplierId = text(input.supplierId, 'Supplier');
  const currency = text(input.currency, 'Currency', 3).toUpperCase();
  if (!supportedCurrencies.has(currency)) throw new HttpsError('invalid-argument', 'Currency is unsupported.');
  const exchangeRateMicros = integer(input.exchangeRateMicros, 'Exchange rate', { min: 1, max: 1_000_000_000 });
  if (!Array.isArray(input.items) || input.items.length === 0 || input.items.length > 100) {
    throw new HttpsError('invalid-argument', 'Add between one and 100 order lines.');
  }
  const seenProducts = new Set();
  const lines = input.items.map((line) => {
    const productId = text(line.productId, 'Product');
    if (seenProducts.has(productId)) throw new HttpsError('invalid-argument', 'Each product can appear only once.');
    seenProducts.add(productId);
    const quantity = integer(line.quantity, 'Quantity', { min: 1, max: MAX_QUANTITY });
    const unitPriceMinor = integer(line.unitPriceMinor, 'Unit price');
    const discountMinor = integer(line.discountMinor ?? 0, 'Line discount');
    const taxMinor = integer(line.taxMinor ?? 0, 'Line tax');
    let total;
    try { total = calculateLineTotal(quantity, unitPriceMinor, discountMinor, taxMinor); }
    catch (error) { throw new HttpsError('invalid-argument', error.message); }
    return { productId, quantity, unitPriceMinor, discountMinor, taxMinor,
      grossMinor: total.subtotalMinor, totalMinor: total.totalMinor };
  });
  const expenses = {
    shippingMinor: integer(input.shippingMinor ?? 0, 'Shipping'),
    insuranceMinor: integer(input.insuranceMinor ?? 0, 'Insurance'),
    customsMinor: integer(input.customsMinor ?? 0, 'Customs'),
    otherExpensesMinor: integer(input.otherExpensesMinor ?? 0, 'Other expenses'),
  };
  const notes = typeof input.notes === 'string' ? input.notes.slice(0, 4000) : '';
  const paymentTerms = typeof input.paymentTerms === 'string' ? input.paymentTerms.slice(0, 300) : '';
  const shippingMethod = typeof input.shippingMethod === 'string' ? input.shippingMethod.slice(0, 80) : '';
  const expectedDeliveryDate = input.expectedDeliveryDate ? new Date(input.expectedDeliveryDate) : null;
  if (expectedDeliveryDate && Number.isNaN(expectedDeliveryDate.getTime())) {
    throw new HttpsError('invalid-argument', 'Expected delivery date is invalid.');
  }
  const paymentDueDate = input.paymentDueDate ? new Date(input.paymentDueDate) : null;
  if (paymentDueDate && Number.isNaN(paymentDueDate.getTime())) {
    throw new HttpsError('invalid-argument', 'Supplier payment due date is invalid.');
  }
  const db = getFirestore();
  const orderRef = db.collection('purchase_orders').doc(orderId);
  const supplierRef = db.collection('suppliers').doc(supplierId);
  const productRefs = lines.map((line) => db.collection('products').doc(line.productId));
  return db.runTransaction(async (transaction) => {
    const orderSnapshot = await transaction.get(orderRef);
    if (!orderSnapshot.exists) throw new HttpsError('not-found', 'Purchase order not found.');
    const order = orderSnapshot.data();
    if (order.status !== 'Draft' || (order.amountPaidMinor ?? 0) !== 0 ||
        (order.items ?? []).some((line) => (line.receivedQty ?? 0) > 0)) {
      throw new HttpsError('failed-precondition', 'Only unpaid, unreceived draft orders can be edited.');
    }
    const supplierSnapshot = await transaction.get(supplierRef);
    const productSnapshots = [];
    for (const ref of productRefs) productSnapshots.push(await transaction.get(ref));
    if (!supplierSnapshot.exists || supplierSnapshot.data().active === false) {
      throw new HttpsError('not-found', 'Supplier is missing or archived.');
    }
    const enriched = lines.map((line, index) => {
      const product = productSnapshots[index];
      if (!product.exists || product.data().active === false) {
        throw new HttpsError('not-found', 'An order product is missing or archived.');
      }
      return { ...line, productName: product.data().name, sku: product.data().sku ?? product.id };
    });
    const subtotalMinor = sumMinor(enriched.map((line) => line.grossMinor), 'Purchase subtotal');
    const discountMinor = sumMinor(enriched.map((line) => line.discountMinor), 'Purchase discount');
    const taxMinor = sumMinor(enriched.map((line) => line.taxMinor), 'Purchase tax');
    const additionalCostMinor = Object.values(expenses).reduce((sum, value) => sum + value, 0);
    const totalMinor = sumMinor([subtotalMinor - discountMinor, taxMinor, additionalCostMinor], 'Purchase total');
    const costs = allocateByBasis(additionalCostMinor, enriched.map((line) => ({ basis: line.grossMinor })));
    const orderLines = enriched.map((line, index) => ({
      productId: line.productId, productName: line.productName, sku: line.sku,
      quantity: line.quantity, receivedQty: 0, damagedQty: 0, missingQty: 0,
      unitPriceMinor: line.unitPriceMinor, discountMinor: line.discountMinor,
      taxMinor: line.taxMinor, totalMinor: line.totalMinor,
      allocatedImportCostMinor: costs[index],
      landedUnitCostBaseMinor: Math.round(convertMinor(
        line.totalMinor + costs[index], exchangeRateMicros,
      ) / line.quantity),
    }));
    transaction.update(orderRef, {
      supplierId, supplierName: supplierSnapshot.data().name,
      currency, exchangeRateMicros, expectedDeliveryDate, paymentDueDate,
      paymentTerms, shippingMethod, items: orderLines,
      subtotalMinor, discountMinor, taxMinor, ...expenses,
      totalMinor, remainingMinor: totalMinor, paymentStatus: 'Unpaid',
      notes, updatedBy: request.auth.uid, updatedAt: FieldValue.serverTimestamp(),
    });
    return { id: orderId, number: order.number, totalMinor };
  });
});

const purchaseTransitions = {
  Draft: ['Pending Approval', 'Ordered', 'Cancelled'],
  'Pending Approval': ['Ordered', 'Cancelled'],
  Ordered: ['Preparing', 'In Transit', 'Shipped', 'Cancelled'],
  Preparing: ['In Transit', 'Shipped', 'Cancelled'],
  Shipped: ['In Transit', 'Partially Received', 'Received'],
  'In Transit': ['Partially Received', 'Received'],
  'Partially Received': ['In Transit', 'Received', 'Completed'],
  Received: ['Completed'],
  Completed: [],
  Cancelled: [],
};

export const updatePurchaseOrderStatus = callable(purchasingRoles, async (request) => {
  const orderId = text(request.data?.orderId, 'Purchase order');
  const nextStatus = text(request.data?.status, 'Status', 40);
  if (!purchaseTransitions[nextStatus]) throw new HttpsError('invalid-argument', 'Unknown purchase order status.');
  const db = getFirestore();
  const ref = db.collection('purchase_orders').doc(orderId);
  await db.runTransaction(async (transaction) => {
    const snapshot = await transaction.get(ref);
    if (!snapshot.exists) throw new HttpsError('not-found', 'Purchase order not found.');
    const current = snapshot.data().status;
    if (['Partially Received', 'Received'].includes(nextStatus)) {
      throw new HttpsError('failed-precondition', 'Receiving updates purchase order completion.');
    }
    if (nextStatus === 'Completed' && snapshot.data().items.some((line) => line.receivedQty < line.quantity)) {
      throw new HttpsError('failed-precondition', 'Every order line must be fully received before completion.');
    }
    if (nextStatus === 'Cancelled' && snapshot.data().items.some((line) => line.receivedQty > 0)) {
      throw new HttpsError('failed-precondition', 'An order with received goods needs a stock reversal before cancellation.');
    }
    if (nextStatus === 'Cancelled' && (snapshot.data().amountPaidMinor ?? 0) > 0) {
      throw new HttpsError('failed-precondition', 'Record and reconcile the supplier refund before cancelling a paid order.');
    }
    if (!purchaseTransitions[current]?.includes(nextStatus)) {
      throw new HttpsError('failed-precondition', `Cannot move a purchase order from ${current} to ${nextStatus}.`);
    }
    transaction.update(ref, { status: nextStatus, updatedBy: request.auth.uid,
      updatedAt: FieldValue.serverTimestamp() });
  });
  return { orderId, status: nextStatus };
});

export const recordSupplierPayment = callable(paymentRoles, async (request) => {
  const orderId = text(request.data?.purchaseOrderId, 'Purchase order');
  const idempotencyKey = idempotency(request.data?.idempotencyKey, 'Payment key');
  const amountMinor = integer(request.data?.amountMinor, 'Payment amount', { min: 1 });
  const paymentMethod = text(request.data?.paymentMethod, 'Payment method', 40);
  const attachment = documentAttachmentFields(
    request.data ?? {}, 'supplier_payment_documents', idempotencyKey,
  );
  const db = getFirestore();
  const orderRef = db.collection('purchase_orders').doc(orderId);
  const paymentRef = db.collection('supplier_payments').doc(idempotencyKey);
  return db.runTransaction(async (transaction) => {
    const prior = await transaction.get(paymentRef);
    if (prior.exists) {
      if (prior.data().purchaseOrderId !== orderId || prior.data().amountMinor !== amountMinor) {
        throw new HttpsError('already-exists', 'Payment key was already used for a different payment.');
      }
      return { duplicate: true, paymentId: idempotencyKey };
    }
    const snapshot = await transaction.get(orderRef);
    if (!snapshot.exists) throw new HttpsError('not-found', 'Purchase order not found.');
    const order = snapshot.data();
    if (order.status === 'Cancelled') throw new HttpsError('failed-precondition', 'Cancelled orders cannot be paid.');
    const remaining = Math.max(0, order.totalMinor - order.amountPaidMinor);
    if (amountMinor > remaining) throw new HttpsError('failed-precondition', 'Payment exceeds the outstanding balance.');
    const paid = order.amountPaidMinor + amountMinor;
    const paymentStatus = paid === order.totalMinor ? 'Paid' : 'Partially Paid';
    transaction.create(paymentRef, {
      purchaseOrderId: orderId, orderNumber: order.number,
      supplierId: order.supplierId, supplierName: order.supplierName,
      amountMinor, currency: order.currency, exchangeRateMicros: order.exchangeRateMicros,
      paymentMethod, reference: typeof request.data.reference === 'string' ? request.data.reference.slice(0, 120) : '',
      notes: typeof request.data.notes === 'string' ? request.data.notes.slice(0, 2000) : '',
      ...attachment,
      paymentDate: FieldValue.serverTimestamp(), createdBy: request.auth.uid,
      createdAt: FieldValue.serverTimestamp(),
    });
    transaction.update(orderRef, { amountPaidMinor: paid,
      remainingMinor: order.totalMinor - paid, paymentStatus,
      updatedBy: request.auth.uid, updatedAt: FieldValue.serverTimestamp() });
    return { paymentId: paymentRef.id, remainingMinor: order.totalMinor - paid, status: paymentStatus };
  });
});

export const recordSupplierRefund = callable(paymentRoles, async (request) => {
  const orderId = text(request.data?.purchaseOrderId, 'Purchase order');
  const idempotencyKey = idempotency(request.data?.idempotencyKey, 'Refund key');
  const amountMinor = integer(request.data?.amountMinor, 'Refund amount', { min: 1 });
  const paymentMethod = text(request.data?.paymentMethod, 'Payment method', 40);
  if (!['Cash', 'Bank Transfer', 'Credit Card', 'Online Payment', 'Other'].includes(paymentMethod)) {
    throw new HttpsError('invalid-argument', 'Payment method is unsupported.');
  }
  const db = getFirestore();
  const orderRef = db.collection('purchase_orders').doc(orderId);
  const refundRef = db.collection('supplier_refunds').doc(idempotencyKey);
  return db.runTransaction(async (transaction) => {
    const prior = await transaction.get(refundRef);
    if (prior.exists) {
      if (prior.data().purchaseOrderId !== orderId || prior.data().amountMinor !== amountMinor) {
        throw new HttpsError('already-exists', 'Refund key was already used for a different refund.');
      }
      return { duplicate: true, refundId: idempotencyKey };
    }
    const orderSnapshot = await transaction.get(orderRef);
    if (!orderSnapshot.exists) throw new HttpsError('not-found', 'Purchase order not found.');
    const order = orderSnapshot.data();
    if (order.status === 'Cancelled') throw new HttpsError('failed-precondition', 'Cancelled purchase orders cannot receive refunds.');
    const paid = order.amountPaidMinor ?? 0;
    if (amountMinor > paid) throw new HttpsError('failed-precondition', 'Refund exceeds the amount paid to the supplier.');
    const nextPaid = paid - amountMinor;
    const paymentStatus = nextPaid === order.totalMinor ? 'Paid' : nextPaid > 0 ? 'Partially Paid' : 'Unpaid';
    transaction.create(refundRef, {
      purchaseOrderId: orderId, orderNumber: order.number,
      supplierId: order.supplierId, supplierName: order.supplierName,
      amountMinor, currency: order.currency, exchangeRateMicros: order.exchangeRateMicros,
      paymentMethod,
      reference: typeof request.data.reference === 'string' ? request.data.reference.slice(0, 120) : '',
      notes: typeof request.data.notes === 'string' ? request.data.notes.slice(0, 2000) : '',
      refundedAt: FieldValue.serverTimestamp(), createdBy: request.auth.uid,
      createdAt: FieldValue.serverTimestamp(),
    });
    transaction.update(orderRef, {
      amountPaidMinor: nextPaid,
      remainingMinor: order.totalMinor - nextPaid,
      paymentStatus,
      updatedBy: request.auth.uid, updatedAt: FieldValue.serverTimestamp(),
    });
    return { refundId: refundRef.id, remainingMinor: order.totalMinor - nextPaid, paymentStatus };
  });
});

export const createShipment = callable(['administrator', 'manager', 'warehouse'], async (request) => {
  const input = request.data ?? {};
  const orderIds = input.purchaseOrderIds;
  if (!Array.isArray(orderIds) || orderIds.length === 0 || orderIds.length > 30 ||
      orderIds.some((id) => typeof id !== 'string') || new Set(orderIds).size !== orderIds.length) {
    throw new HttpsError('invalid-argument', 'Select between one and 30 unique purchase orders.');
  }
  const company = text(input.shippingCompany, 'Shipping company', 160);
  const method = text(input.shippingMethod, 'Shipping method', 30);
  const departureDate = optionalDate(input.departureDate, 'Departure date');
  const estimatedArrivalDate = optionalDate(input.estimatedArrivalDate, 'Estimated arrival date');
  if (departureDate && estimatedArrivalDate && estimatedArrivalDate < departureDate) {
    throw new HttpsError('invalid-argument', 'Estimated arrival cannot be before departure.');
  }
  if (!['Air', 'Sea', 'Express', 'Other'].includes(method)) {
    throw new HttpsError('invalid-argument', 'Shipping method is invalid.');
  }
  if (!Array.isArray(input.allocations) || input.allocations.length === 0 || input.allocations.length > 3000) {
    throw new HttpsError('invalid-argument', 'Allocate at least one product quantity to this shipment.');
  }
  const allocations = input.allocations.map((line) => {
    const purchaseOrderId = text(line?.purchaseOrderId, 'Allocation purchase order', 128);
    const productId = text(line?.productId, 'Allocation product', 128);
    if (!orderIds.includes(purchaseOrderId)) {
      throw new HttpsError('invalid-argument', 'An allocation references an unselected purchase order.');
    }
    return {
      purchaseOrderId, productId,
      quantity: integer(line?.quantity, 'Allocated quantity', { min: 1, max: MAX_QUANTITY }),
    };
  });
  if (new Set(allocations.map((line) => `${line.purchaseOrderId}:${line.productId}`)).size !== allocations.length) {
    throw new HttpsError('invalid-argument', 'Each product may have only one allocation per purchase order.');
  }
  const db = getFirestore();
  const orderRefs = orderIds.map((id) => db.collection('purchase_orders').doc(id));
  const shipmentRef = db.collection('shipments').doc();
  return db.runTransaction(async (transaction) => {
    const snapshots = [];
    for (const ref of orderRefs) snapshots.push(await transaction.get(ref));
    if (snapshots.some((snapshot) => !snapshot.exists || snapshot.data().status === 'Cancelled')) {
      throw new HttpsError('failed-precondition', 'Every selected purchase order must exist and remain active.');
    }
    const supplierId = snapshots[0].data().supplierId;
    if (snapshots.some((snapshot) => snapshot.data().supplierId !== supplierId)) {
      throw new HttpsError('failed-precondition', 'A shipment can contain orders from one supplier.');
    }
    if (snapshots.some((snapshot) => !['Ordered', 'Preparing', 'Shipped', 'In Transit', 'Partially Received'].includes(snapshot.data().status))) {
      throw new HttpsError('failed-precondition', 'Orders must be placed before creating a shipment.');
    }
    const allocationByOrder = new Map(orderIds.map((id) => [id, new Map()]));
    for (const line of allocations) {
      const perProduct = allocationByOrder.get(line.purchaseOrderId);
      perProduct.set(line.productId, line.quantity);
    }
    if ([...allocationByOrder.values()].some((items) => items.size === 0)) {
      throw new HttpsError('invalid-argument', 'Allocate at least one line from every selected purchase order.');
    }
    const activeShipmentsByOrder = new Map();
    for (const orderId of orderIds) {
      const query = db.collection('shipments').where('purchaseOrderIds', 'array-contains', orderId);
      activeShipmentsByOrder.set(orderId, await transaction.get(query));
    }
    const allocationsByOrder = {};
    for (let index = 0; index < orderIds.length; index++) {
      const orderId = orderIds[index];
      const order = snapshots[index].data();
      const remainingByProduct = new Map();
      for (const line of order.items ?? []) {
        remainingByProduct.set(line.productId, line.quantity - (line.receivedQty ?? 0));
      }
      const alreadyAllocated = new Map();
      for (const shipmentSnapshot of activeShipmentsByOrder.get(orderId).docs) {
        const existing = shipmentSnapshot.data().allocationsByOrder?.[orderId] ?? {};
        for (const [productId, value] of Object.entries(existing)) {
          const pending = pendingShipmentQuantity(value);
          alreadyAllocated.set(productId, (alreadyAllocated.get(productId) ?? 0) + pending);
        }
      }
      const selected = allocationByOrder.get(orderId);
      const allocatedLines = {};
      for (const [productId, quantity] of selected) {
        if (!remainingByProduct.has(productId)) {
          throw new HttpsError('invalid-argument', 'A shipment allocation references a product outside its purchase order.');
        }
        const available = remainingByProduct.get(productId) - (alreadyAllocated.get(productId) ?? 0);
        if (quantity > available) {
          throw new HttpsError('failed-precondition', 'Shipment allocations exceed the unreceived purchase order quantity.');
        }
        allocatedLines[productId] = { quantity, acceptedQty: 0, damagedQty: 0, missingQty: 0 };
      }
      allocationsByOrder[orderId] = allocatedLines;
    }
    const supplierName = snapshots[0].data().supplierName;
    transaction.create(shipmentRef, {
      purchaseOrderIds: orderIds, supplierId, supplierName,
      allocationsByOrder,
      shippingCompany: company,
      trackingNumber: typeof input.trackingNumber === 'string' ? input.trackingNumber.slice(0, 160) : '',
      shippingMethod: method,
      departureDate,
      estimatedArrivalDate,
      actualArrivalDate: null,
      status: 'Preparing',
      statusHistory: [{ status: 'Preparing', changedAt: new Date(), changedBy: request.auth.uid }],
      shippingCostMinor: integer(input.shippingCostMinor ?? 0, 'Shipping cost'),
      customsMinor: integer(input.customsMinor ?? 0, 'Customs cost'),
      insuranceMinor: integer(input.insuranceMinor ?? 0, 'Insurance cost'),
      otherExpensesMinor: integer(input.otherExpensesMinor ?? 0, 'Other expenses'),
      currency: snapshots[0].data().currency,
      notes: typeof input.notes === 'string' ? input.notes.slice(0, 3000) : '',
      createdBy: request.auth.uid, createdAt: FieldValue.serverTimestamp(),
      updatedAt: FieldValue.serverTimestamp(),
    });
    for (let index = 0; index < orderRefs.length; index++) {
      const order = snapshots[index].data();
      transaction.update(orderRefs[index], {
        shipmentIds: [...(order.shipmentIds ?? []), shipmentRef.id],
        status: order.status === 'Partially Received' ? 'Partially Received' : 'Shipped',
        updatedBy: request.auth.uid, updatedAt: FieldValue.serverTimestamp(),
      });
    }
    return { id: shipmentRef.id };
  });
});

export const updateShipmentStatus = callable(['administrator', 'manager', 'warehouse'], async (request) => {
  const shipmentId = text(request.data?.shipmentId, 'Shipment');
  const status = text(request.data?.status, 'Status', 40);
  const transitions = {
    Preparing: ['Ready for Dispatch', 'Dispatched'],
    'Ready for Dispatch': ['Dispatched'],
    Dispatched: ['In Transit', 'Customs Clearance', 'Arrived'],
    'In Transit': ['Customs Clearance', 'Arrived'],
    'Customs Clearance': ['In Transit', 'Arrived'],
    Arrived: ['Delivered'], Delivered: ['Completed'], Completed: [],
  };
  const db = getFirestore();
  const ref = db.collection('shipments').doc(shipmentId);
  await db.runTransaction(async (transaction) => {
    const snapshot = await transaction.get(ref);
    if (!snapshot.exists) throw new HttpsError('not-found', 'Shipment not found.');
    if (!transitions[snapshot.data().status]?.includes(status)) {
      throw new HttpsError('failed-precondition', 'Invalid shipment status transition.');
    }
    if (status === 'Completed') {
      const allocationsByOrder = snapshot.data().allocationsByOrder ?? {};
      const unresolved = hasUnresolvedShipmentAllocation(allocationsByOrder);
      if (unresolved) {
        throw new HttpsError('failed-precondition', 'Reconcile all allocated quantities as accepted, damaged, or missing before completing the shipment.');
      }
    }
    transaction.update(ref, { status,
      ...(status === 'Arrived' ? { actualArrivalDate: FieldValue.serverTimestamp() } : {}),
      statusHistory: FieldValue.arrayUnion({ status, changedAt: new Date(), changedBy: request.auth.uid }),
      updatedBy: request.auth.uid, updatedAt: FieldValue.serverTimestamp() });
  });
  return { shipmentId, status };
});

export const recordGoodsReceipt = callable(receivingRoles, async (request) => {
  const input = request.data ?? {};
  const orderId = text(input.purchaseOrderId, 'Purchase order');
  const shipmentId = typeof input.shipmentId === 'string' && input.shipmentId.trim()
    ? text(input.shipmentId, 'Shipment', 128) : null;
  const idempotencyKey = text(input.idempotencyKey, 'Receipt key', 100);
  if (!/^[A-Za-z0-9_-]{8,100}$/.test(idempotencyKey)) {
    throw new HttpsError('invalid-argument', 'Receipt key format is invalid.');
  }
  if (!Array.isArray(input.items) || input.items.length === 0 || input.items.length > 100) {
    throw new HttpsError('invalid-argument', 'Add at least one receipt line.');
  }
  const notes = typeof input.notes === 'string' ? input.notes.slice(0, 4000) : '';
  const attachment = documentAttachmentFields(
    input, 'goods_receipt_documents', idempotencyKey,
  );
  const db = getFirestore();
  const receiptRef = db.collection('goods_receipts').doc(idempotencyKey);
  const orderRef = db.collection('purchase_orders').doc(orderId);
  const shipmentRef = shipmentId ? db.collection('shipments').doc(shipmentId) : null;
  return db.runTransaction(async (transaction) => {
    const priorReceipt = await transaction.get(receiptRef);
    if (priorReceipt.exists) return { duplicate: true, receiptId: idempotencyKey };
    const orderSnapshot = await transaction.get(orderRef);
    if (!orderSnapshot.exists) throw new HttpsError('not-found', 'Purchase order not found.');
    const order = orderSnapshot.data();
    const shipmentSnapshot = shipmentRef ? await transaction.get(shipmentRef) : null;
    let unlinkedShipments = null;
    if (shipmentId) {
      if (!shipmentSnapshot?.exists) throw new HttpsError('not-found', 'Shipment not found.');
      const shipment = shipmentSnapshot.data();
      if (!(shipment.purchaseOrderIds ?? []).includes(orderId)) {
        throw new HttpsError('failed-precondition', 'The shipment does not contain this purchase order.');
      }
      if (!['Arrived', 'Delivered', 'Completed'].includes(shipment.status)) {
        throw new HttpsError('failed-precondition', 'A shipment must be marked arrived before its goods can be received.');
      }
      if (shipment.allocationsByOrder?.[orderId] == null) {
        const query = db.collection('shipments').where('purchaseOrderIds', 'array-contains', orderId);
        unlinkedShipments = await transaction.get(query);
      }
    } else {
      const query = db.collection('shipments').where('purchaseOrderIds', 'array-contains', orderId);
      unlinkedShipments = await transaction.get(query);
    }
    if (['Draft', 'Pending Approval', 'Cancelled', 'Completed'].includes(order.status)) {
      throw new HttpsError('failed-precondition', `Goods cannot be received while the order is ${order.status}.`);
    }
    const lines = order.items;
    const parsed = input.items.map((line) => {
      const index = lines.findIndex((item) => item.productId === line.productId);
      if (index < 0) throw new HttpsError('invalid-argument', 'Receipt contains a product outside this order.');
      const acceptedQty = integer(line.acceptedQty, 'Accepted quantity', { max: MAX_QUANTITY });
      const damagedQty = integer(line.damagedQty ?? 0, 'Damaged quantity', { max: MAX_QUANTITY });
      const missingQty = integer(line.missingQty ?? 0, 'Missing quantity', { max: MAX_QUANTITY });
      const remaining = lines[index].quantity - lines[index].receivedQty;
      if (acceptedQty + damagedQty > remaining || missingQty > remaining - acceptedQty - damagedQty) {
        throw new HttpsError('failed-precondition', 'Receipt quantities exceed the order quantity remaining.');
      }
      return { index, acceptedQty, damagedQty, missingQty, productId: line.productId };
    });
    if (new Set(parsed.map((line) => line.productId)).size !== parsed.length) {
      throw new HttpsError('invalid-argument', 'Each product may appear only once per receipt.');
    }
    if (parsed.every((line) => line.acceptedQty + line.damagedQty + line.missingQty === 0)) {
      throw new HttpsError('invalid-argument', 'Enter a received, damaged, or missing quantity.');
    }
    let updatedShipmentAllocations = null;
    const shipmentAllocation = shipmentSnapshot?.data().allocationsByOrder?.[orderId] ?? null;
    if (shipmentId && shipmentAllocation !== null) {
      updatedShipmentAllocations = { ...(shipmentSnapshot.data().allocationsByOrder ?? {}) };
      const orderAllocation = { ...shipmentAllocation };
      for (const line of parsed) {
        const allocation = orderAllocation[line.productId];
        if (!allocation) {
          throw new HttpsError('failed-precondition', 'This product was not allocated to the selected shipment.');
        }
        const result = applyShipmentReceipt(allocation, line);
        if (!result.ok) {
          throw new HttpsError('failed-precondition', 'Receipt quantities exceed this shipment line allocation.');
        }
        orderAllocation[line.productId] = result.allocation;
      }
      updatedShipmentAllocations[orderId] = orderAllocation;
    } else if (unlinkedShipments) {
      const reservedByProduct = new Map();
      for (const existingShipment of unlinkedShipments.docs) {
        const allocatedLines = existingShipment.data().allocationsByOrder?.[orderId] ?? {};
        for (const [productId, allocation] of Object.entries(allocatedLines)) {
          const pending = pendingShipmentQuantity(allocation);
          reservedByProduct.set(productId, (reservedByProduct.get(productId) ?? 0) + pending);
        }
      }
      for (const line of parsed) {
        const orderLine = lines[line.index];
        const unreceived = orderLine.quantity - orderLine.receivedQty;
        const unallocated = unreceived - (reservedByProduct.get(line.productId) ?? 0);
        if (line.acceptedQty + line.damagedQty > unallocated) {
          throw new HttpsError('failed-precondition', 'This quantity is reserved for a linked shipment. Choose its shipment or receive only the unallocated quantity.');
        }
      }
    }
    const warehouseId = 'default';
    const warehouseRef = db.collection('warehouses').doc(warehouseId);
    const relevant = parsed.filter((line) => line.acceptedQty > 0);
    const productRefs = relevant.map((line) => db.collection('products').doc(line.productId));
    const balanceRefs = relevant.map((line) => db.collection('inventory_balances').doc(`${warehouseId}_${line.productId}`));
    const warehouseSnapshot = await transaction.get(warehouseRef);
    const productSnapshots = [];
    const balanceSnapshots = [];
    for (const ref of productRefs) productSnapshots.push(await transaction.get(ref));
    for (const ref of balanceRefs) balanceSnapshots.push(await transaction.get(ref));
    if (productSnapshots.some((snapshot) => !snapshot.exists)) {
      throw new HttpsError('not-found', 'A received product no longer exists.');
    }
    const updatedLines = lines.map((line) => ({ ...line }));
    const movements = [];
    for (const line of parsed) {
      const orderLine = updatedLines[line.index];
      orderLine.receivedQty += line.acceptedQty + line.damagedQty;
      orderLine.damagedQty += line.damagedQty;
      orderLine.missingQty += line.missingQty;
      if (line.acceptedQty === 0) continue;
      const index = relevant.findIndex((item) => item.productId === line.productId);
      const balance = balanceSnapshots[index].exists ? balanceSnapshots[index].data() : {};
      const previous = integer(balance.onHand ?? 0, 'Current stock', { max: Number.MAX_SAFE_INTEGER });
      const reserved = integer(balance.reserved ?? 0, 'Reserved stock', { max: Number.MAX_SAFE_INTEGER });
      const oldAverage = integer(balance.averageCostMinor ?? 0, 'Current average cost', { max: Number.MAX_SAFE_INTEGER });
      const landedUnitCost = orderLine.landedUnitCostBaseMinor;
      const quantityBig = BigInt(previous) + BigInt(line.acceptedQty);
      if (quantityBig > BigInt(Number.MAX_SAFE_INTEGER)) {
        throw new HttpsError('failed-precondition', 'Stock quantity exceeds the supported limit.');
      }
      const quantity = Number(quantityBig);
      const newAverage = weightedAverageCost(previous, oldAverage, line.acceptedQty, landedUnitCost).averageCostMinor;
      const valueBig = BigInt(quantity) * BigInt(newAverage);
      if (valueBig > BigInt(Number.MAX_SAFE_INTEGER)) {
        throw new HttpsError('failed-precondition', 'Inventory value exceeds the supported precision.');
      }
      const valueMinor = Number(valueBig);
      movements.push({
        balanceRef: balanceRefs[index], productId: line.productId,
        before: previous, quantity: line.acceptedQty, after: quantity,
        reserved, averageCostMinor: newAverage, inventoryValueMinor: valueMinor,
        unitCostMinor: landedUnitCost,
      });
    }
    const complete = updatedLines.every((line) => line.receivedQty >= line.quantity);
    const hasReceipt = updatedLines.some((line) => line.receivedQty > 0);
    const nextStatus = complete ? 'Received' : hasReceipt ? 'Partially Received' : order.status;
    const movementRefs = movements.map(() => db.collection('stock_movements').doc());
    if (!warehouseSnapshot.exists) transaction.create(warehouseRef, {
      name: 'Main warehouse', active: true,
      createdBy: request.auth.uid, createdAt: FieldValue.serverTimestamp(),
    });
    for (let index = 0; index < movements.length; index++) {
      const movement = movements[index];
      transaction.set(movement.balanceRef, {
        productId: movement.productId, warehouseId,
        onHand: movement.after, reserved: movement.reserved,
        averageCostMinor: movement.averageCostMinor,
        inventoryValueMinor: movement.inventoryValueMinor,
        currency: 'USD', updatedBy: request.auth.uid,
        updatedAt: FieldValue.serverTimestamp(),
      });
      transaction.create(movementRefs[index], {
        productId: movement.productId, warehouseId,
        type: 'goods_receipt', previousQuantity: movement.before,
        quantityChanged: movement.quantity, newQuantity: movement.after,
        unitCostMinor: movement.unitCostMinor, currency: 'USD',
        purchaseOrderId: orderId, goodsReceiptId: idempotencyKey,
        userId: request.auth.uid, reason: 'Goods received', notes,
        createdAt: FieldValue.serverTimestamp(),
      });
    }
    transaction.create(receiptRef, {
      purchaseOrderId: orderId, orderNumber: order.number,
      supplierId: order.supplierId, shipmentId, warehouseId,
      items: parsed.map((line) => ({ ...line })),
      notes, ...attachment, receivedBy: request.auth.uid,
      receivedAt: FieldValue.serverTimestamp(),
    });
    if (updatedShipmentAllocations !== null) {
      transaction.update(shipmentRef, {
        allocationsByOrder: updatedShipmentAllocations,
        updatedBy: request.auth.uid, updatedAt: FieldValue.serverTimestamp(),
      });
    }
    transaction.update(orderRef, {
      items: updatedLines, status: nextStatus,
      updatedBy: request.auth.uid, updatedAt: FieldValue.serverTimestamp(),
    });
    return { duplicate: false, receiptId: idempotencyKey, status: nextStatus,
      movements: movementRefs.map((ref) => ref.id) };
  });
});

export const performStockOperation = callable(receivingRoles, async (request) => {
  const input = request.data ?? {};
  const operationId = text(input.idempotencyKey, 'Operation key', 100);
  if (!/^[A-Za-z0-9_-]{8,100}$/.test(operationId)) {
    throw new HttpsError('invalid-argument', 'Operation key format is invalid.');
  }
  const productId = text(input.productId, 'Product');
  const warehouseId = text(input.warehouseId ?? 'default', 'Warehouse', 120);
  const type = text(input.type, 'Stock operation', 30);
  const allowed = ['intake', 'deduction', 'adjustment', 'damage', 'loss', 'reserve', 'release', 'transfer'];
  if (!allowed.includes(type)) throw new HttpsError('invalid-argument', 'Stock operation is invalid.');
  const quantity = integer(input.quantity, 'Quantity', { min: 1, max: MAX_QUANTITY });
  const targetWarehouseId = type === 'transfer' ? text(input.targetWarehouseId, 'Target warehouse', 120) : null;
  if (targetWarehouseId === warehouseId) throw new HttpsError('invalid-argument', 'Choose a different target warehouse.');
  const unitCostMinor = type === 'intake'
    ? integer(input.unitCostMinor, 'Unit cost', { min: 0 }) : null;
  const countedQuantity = type === 'adjustment'
    ? integer(input.countedQuantity, 'Counted quantity', { max: MAX_QUANTITY }) : null;
  const reason = text(input.reason, 'Reason', 300);
  const notes = typeof input.notes === 'string' ? input.notes.slice(0, 3000) : '';
  const db = getFirestore();
  const operationRef = db.collection('stock_operations').doc(operationId);
  const productRef = db.collection('products').doc(productId);
  const sourceWarehouseRef = db.collection('warehouses').doc(warehouseId);
  const sourceBalanceRef = db.collection('inventory_balances').doc(`${warehouseId}_${productId}`);
  const targetWarehouseRef = targetWarehouseId ? db.collection('warehouses').doc(targetWarehouseId) : null;
  const targetBalanceRef = targetWarehouseId ? db.collection('inventory_balances').doc(`${targetWarehouseId}_${productId}`) : null;
  return db.runTransaction(async (transaction) => {
    const prior = await transaction.get(operationRef);
    if (prior.exists) return { duplicate: true, operationId };
    const productSnapshot = await transaction.get(productRef);
    const sourceWarehouseSnapshot = await transaction.get(sourceWarehouseRef);
    const sourceBalanceSnapshot = await transaction.get(sourceBalanceRef);
    const targetWarehouseSnapshot = targetWarehouseRef ? await transaction.get(targetWarehouseRef) : null;
    const targetBalanceSnapshot = targetBalanceRef ? await transaction.get(targetBalanceRef) : null;
    if (!productSnapshot.exists || productSnapshot.data().active === false) {
      throw new HttpsError('not-found', 'Product is missing or archived.');
    }
    const source = sourceBalanceSnapshot.exists ? sourceBalanceSnapshot.data() : {};
    const before = integer(source.onHand ?? 0, 'Current stock', { max: Number.MAX_SAFE_INTEGER });
    const reserved = integer(source.reserved ?? 0, 'Reserved quantity', { max: Number.MAX_SAFE_INTEGER });
    const avg = integer(source.averageCostMinor ?? 0, 'Average cost', { max: Number.MAX_SAFE_INTEGER });
    let delta = 0;
    let nextOnHand = before;
    let nextReserved = reserved;
    let nextAverage = avg;
    const movementRefs = [];
    if (type === 'intake') {
      delta = quantity;
      nextOnHand += quantity;
      const total = BigInt(before) + BigInt(quantity);
      if (total > BigInt(Number.MAX_SAFE_INTEGER)) throw new HttpsError('failed-precondition', 'Stock quantity exceeds the supported limit.');
      nextOnHand = Number(total);
      if (nextOnHand > 0) nextAverage = weightedAverageCost(before, avg, quantity, unitCostMinor).averageCostMinor;
    } else if (type === 'adjustment') {
      delta = countedQuantity - before;
      nextOnHand = countedQuantity;
      if (nextOnHand < reserved) throw new HttpsError('failed-precondition', 'Counted stock cannot be less than reserved stock.');
    } else if (type === 'reserve') {
      if (quantity > before - reserved) throw new HttpsError('failed-precondition', 'Not enough unreserved stock.');
      nextReserved += quantity;
    } else if (type === 'release') {
      if (quantity > reserved) throw new HttpsError('failed-precondition', 'Cannot release more stock than reserved.');
      nextReserved -= quantity;
    } else if (type === 'transfer') {
      if (quantity > before - reserved) throw new HttpsError('failed-precondition', 'Not enough available stock to transfer.');
      nextOnHand -= quantity;
      delta = -quantity;
    } else {
      if (quantity > before - reserved) throw new HttpsError('failed-precondition', 'Not enough available stock.');
      nextOnHand -= quantity;
      delta = -quantity;
    }
    const sourceValue = BigInt(nextOnHand) * BigInt(nextAverage);
    if (sourceValue > BigInt(Number.MAX_SAFE_INTEGER)) throw new HttpsError('failed-precondition', 'Inventory value exceeds supported precision.');
    const sourceMovement = db.collection('stock_movements').doc();
    movementRefs.push(sourceMovement);
    if (!sourceWarehouseSnapshot.exists) transaction.create(sourceWarehouseRef, {
      name: warehouseId === 'default' ? 'Main warehouse' : warehouseId,
      active: true, createdBy: request.auth.uid, createdAt: FieldValue.serverTimestamp(),
    });
    transaction.set(sourceBalanceRef, {
      productId, warehouseId, onHand: nextOnHand, reserved: nextReserved,
      averageCostMinor: nextAverage, inventoryValueMinor: Number(sourceValue), currency: 'USD',
      updatedBy: request.auth.uid, updatedAt: FieldValue.serverTimestamp(),
    });
    transaction.create(sourceMovement, {
      productId, warehouseId, type, previousQuantity: before,
      quantityChanged: type === 'adjustment' ? delta : type === 'reserve' || type === 'release' ? 0 : delta,
      newQuantity: nextOnHand, previousReserved: reserved, reservedQuantityChanged: nextReserved - reserved,
      newReserved: nextReserved, unitCostMinor: nextAverage, currency: 'USD',
      operationId, userId: request.auth.uid, reason, notes,
      createdAt: FieldValue.serverTimestamp(),
    });
    if (type === 'transfer') {
      const target = targetBalanceSnapshot.exists ? targetBalanceSnapshot.data() : {};
      const targetBefore = integer(target.onHand ?? 0, 'Target stock', { max: Number.MAX_SAFE_INTEGER });
      const targetReserved = integer(target.reserved ?? 0, 'Target reserved', { max: Number.MAX_SAFE_INTEGER });
      const targetQuantity = BigInt(targetBefore) + BigInt(quantity);
      if (targetQuantity > BigInt(Number.MAX_SAFE_INTEGER)) throw new HttpsError('failed-precondition', 'Target stock exceeds the supported limit.');
      const targetAfter = Number(targetQuantity);
      const targetAvg = targetAfter === 0 ? nextAverage : weightedAverageCost(
        targetBefore,
        integer(target.averageCostMinor ?? 0, 'Target average cost', { max: Number.MAX_SAFE_INTEGER }),
        quantity,
        nextAverage,
      ).averageCostMinor;
      const targetValue = BigInt(targetAfter) * BigInt(targetAvg);
      if (targetValue > BigInt(Number.MAX_SAFE_INTEGER)) throw new HttpsError('failed-precondition', 'Target inventory value exceeds supported precision.');
      if (!targetWarehouseSnapshot.exists) transaction.create(targetWarehouseRef, {
        name: targetWarehouseId, active: true,
        createdBy: request.auth.uid, createdAt: FieldValue.serverTimestamp(),
      });
      transaction.set(targetBalanceRef, {
        productId, warehouseId: targetWarehouseId, onHand: targetAfter,
        reserved: targetReserved, averageCostMinor: targetAvg,
        inventoryValueMinor: Number(targetValue), currency: 'USD',
        updatedBy: request.auth.uid, updatedAt: FieldValue.serverTimestamp(),
      });
      const targetMovement = db.collection('stock_movements').doc();
      movementRefs.push(targetMovement);
      transaction.create(targetMovement, {
        productId, warehouseId: targetWarehouseId, type: 'transfer_in',
        previousQuantity: targetBefore, quantityChanged: quantity, newQuantity: targetAfter,
        unitCostMinor: nextAverage, currency: 'USD', operationId,
        userId: request.auth.uid, reason, notes, createdAt: FieldValue.serverTimestamp(),
      });
    }
    transaction.create(operationRef, {
      productId, type, warehouseId, targetWarehouseId,
      quantity: type === 'adjustment' ? delta : quantity,
      unitCostMinor, reason, notes, movementIds: movementRefs.map((ref) => ref.id),
      createdBy: request.auth.uid, createdAt: FieldValue.serverTimestamp(),
    });
    return { duplicate: false, operationId, quantity: nextOnHand, reserved: nextReserved };
  });
});

export const createSalesInvoice = callable(['administrator', 'manager', 'sales'], async (request) => {
  const input = request.data ?? {};
  const customerId = typeof input.customerId === 'string' && input.customerId.length > 0
    ? input.customerId : null;
  const warehouseId = text(input.warehouseId ?? 'default', 'Warehouse', 120);
  const currency = text(input.currency, 'Currency', 3).toUpperCase();
  if (!supportedCurrencies.has(currency)) throw new HttpsError('invalid-argument', 'Currency is unsupported.');
  const exchangeRateMicros = integer(input.exchangeRateMicros ?? 1_000_000, 'Exchange rate', { min: 1, max: 1_000_000_000 });
  if (!Array.isArray(input.items) || input.items.length === 0 || input.items.length > 100) {
    throw new HttpsError('invalid-argument', 'Add between one and 100 invoice lines.');
  }
  const ids = new Set();
  const lines = input.items.map((line) => {
    const productId = text(line.productId, 'Product');
    if (ids.has(productId)) throw new HttpsError('invalid-argument', 'Each product can appear once per invoice.');
    ids.add(productId);
    return {
      productId,
      quantity: integer(line.quantity, 'Quantity', { min: 1, max: MAX_QUANTITY }),
      requestedPriceMinor: line.unitPriceMinor == null ? null : integer(line.unitPriceMinor, 'Unit price'),
      discountMinor: integer(line.discountMinor ?? 0, 'Discount'),
      taxMinor: line.taxMinor == null ? null : integer(line.taxMinor, 'Tax'),
    };
  });
  const additionalChargesMinor = integer(input.additionalChargesMinor ?? 0, 'Additional charges');
  const notes = typeof input.notes === 'string' ? input.notes.slice(0, 4000) : '';
  const terms = typeof input.terms === 'string' ? input.terms.slice(0, 4000) : '';
  const dueDate = input.dueDate ? new Date(input.dueDate) : null;
  if (dueDate && Number.isNaN(dueDate.getTime())) throw new HttpsError('invalid-argument', 'Due date is invalid.');
  const db = getFirestore();
  const customerRef = customerId ? db.collection('customers').doc(customerId) : null;
  const productRefs = lines.map((line) => db.collection('products').doc(line.productId));
  const counterRef = db.collection('sequences').doc('sales_invoices');
  const settingsRef = db.collection('settings').doc('business_profile');
  const invoiceRef = db.collection('sales_invoices').doc();
  const year = new Date().getUTCFullYear();
  return db.runTransaction(async (transaction) => {
    const customerSnapshot = customerRef ? await transaction.get(customerRef) : null;
    const productSnapshots = [];
    for (const ref of productRefs) productSnapshots.push(await transaction.get(ref));
    const counterSnapshot = await transaction.get(counterRef);
    const settingsSnapshot = await transaction.get(settingsRef);
    const defaultTaxRateBps = integer(
      settingsSnapshot.data()?.defaultTaxRateBps ?? 0,
      'Default tax rate',
      { max: 100_000 },
    );
    if (customerId && (!customerSnapshot.exists || customerSnapshot.data().active === false)) {
      throw new HttpsError('not-found', 'Customer is missing or archived.');
    }
    if (customerId && (customerSnapshot.data().currency ?? 'USD') !== currency) {
      throw new HttpsError('failed-precondition', 'Invoice currency must match the customer account currency.');
    }
    const invoiceLines = lines.map((line, index) => {
      const product = productSnapshots[index];
      if (!product.exists || product.data().active === false) throw new HttpsError('not-found', 'An invoice product is missing or archived.');
      const productData = product.data();
      const productCurrency = productData.sellingCurrency ?? 'USD';
      if (productCurrency !== currency) throw new HttpsError('failed-precondition', `${productData.name} is priced in ${productCurrency}.`);
      const catalogPrice = integer(productData.sellingPriceMinor ?? 0, 'Catalog price');
      const role = request.auth.token.role;
      const unitPriceMinor = line.requestedPriceMinor == null || role === 'sales'
        ? catalogPrice : line.requestedPriceMinor;
      let taxMinor;
      let lineTotal;
      try {
        const taxableMinor = line.quantity * unitPriceMinor - line.discountMinor;
        taxMinor = line.taxMinor ?? calculateTaxMinor(taxableMinor, defaultTaxRateBps);
        lineTotal = calculateLineTotal(line.quantity, unitPriceMinor, line.discountMinor, taxMinor);
      }
      catch (error) { throw new HttpsError('invalid-argument', error.message); }
      return {
        productId: line.productId, productName: productData.name,
        sku: productData.sku ?? product.id, quantity: line.quantity,
        unitPriceMinor, discountMinor: line.discountMinor, taxMinor,
        subtotalMinor: lineTotal.subtotalMinor, totalMinor: lineTotal.totalMinor,
      };
    });
    const sequence = counterSnapshot.exists && counterSnapshot.data().year === year
      ? counterSnapshot.data().next : 1;
    const configuredPrefix = settingsSnapshot.data()?.invoiceNumberPrefix;
    const prefix = typeof configuredPrefix === 'string' && /^[A-Z0-9_-]{1,12}$/.test(configuredPrefix)
      ? configuredPrefix : 'INV';
    const number = `${prefix}-${year}-${String(sequence).padStart(6, '0')}`;
    const subtotalMinor = sumMinor(invoiceLines.map((line) => line.subtotalMinor), 'Invoice subtotal');
    const discountMinor = sumMinor(invoiceLines.map((line) => line.discountMinor), 'Invoice discount');
    const taxMinor = sumMinor(invoiceLines.map((line) => line.taxMinor), 'Invoice tax');
    const totalMinor = sumMinor([subtotalMinor - discountMinor, taxMinor, additionalChargesMinor], 'Invoice total');
    transaction.set(counterRef, { year, next: sequence + 1 });
    transaction.create(invoiceRef, {
      number, customerId,
      warehouseId,
      customerName: customerId ? customerSnapshot.data().name : 'Walk-in customer',
      invoiceDate: FieldValue.serverTimestamp(), dueDate,
      paymentTerms: typeof input.paymentTerms === 'string' ? input.paymentTerms.slice(0, 300) : '',
      currency, exchangeRateMicros, status: 'Draft', items: invoiceLines,
      subtotalMinor, discountMinor, taxMinor, additionalChargesMinor, totalMinor,
      amountPaidMinor: 0, remainingMinor: totalMinor,
      costOfGoodsMinor: 0, grossProfitMinor: 0,
      notes, terms, createdBy: request.auth.uid,
      createdAt: FieldValue.serverTimestamp(), updatedAt: FieldValue.serverTimestamp(),
    });
    return { id: invoiceRef.id, number, totalMinor };
  });
});

export const confirmSalesInvoice = callable(['administrator', 'manager', 'sales'], async (request) => {
  const invoiceId = text(request.data?.invoiceId, 'Invoice');
  const db = getFirestore();
  const invoiceRef = db.collection('sales_invoices').doc(invoiceId);
  return db.runTransaction(async (transaction) => {
    const invoiceSnapshot = await transaction.get(invoiceRef);
    if (!invoiceSnapshot.exists) throw new HttpsError('not-found', 'Invoice not found.');
    const invoice = invoiceSnapshot.data();
    if (invoice.status !== 'Draft') {
      if (invoice.stockConfirmed === true) return { duplicate: true, invoiceId, status: invoice.status };
      throw new HttpsError('failed-precondition', 'Only a draft invoice can be confirmed.');
    }
    const customerRef = invoice.customerId ? db.collection('customers').doc(invoice.customerId) : null;
    const warehouseId = invoice.warehouseId ?? 'default';
    const productRefs = invoice.items.map((line) => db.collection('products').doc(line.productId));
    const productSnapshots = [];
    for (const ref of productRefs) productSnapshots.push(await transaction.get(ref));
    const balanceRefs = invoice.items.map((line) => db.collection('inventory_balances').doc(`${warehouseId}_${line.productId}`));
    const customerSnapshot = customerRef ? await transaction.get(customerRef) : null;
    const balanceSnapshots = [];
    for (const ref of balanceRefs) balanceSnapshots.push(await transaction.get(ref));
    if (productSnapshots.some((snapshot) => !snapshot.exists || snapshot.data().active === false)) {
      throw new HttpsError('failed-precondition', 'An invoice product was archived before confirmation.');
    }
    const customerLimit = customerSnapshot?.data()?.creditLimitMinor;
    const priorReceivable = customerSnapshot?.data()?.accountsReceivableMinor ?? 0;
    if (customerRef && Number.isInteger(customerLimit) && customerLimit > 0
        && priorReceivable + invoice.totalMinor - invoice.amountPaidMinor > customerLimit) {
      throw new HttpsError('failed-precondition', 'Invoice would exceed the customer credit limit.');
    }
    const confirmedLines = [];
    const movements = [];
    for (let index = 0; index < invoice.items.length; index++) {
      const line = invoice.items[index];
      const balanceSnapshot = balanceSnapshots[index];
      const balance = balanceSnapshot.exists ? balanceSnapshot.data() : null;
      const onHand = balance?.onHand ?? 0;
      const reserved = balance?.reserved ?? 0;
      if (!Number.isSafeInteger(onHand) || !Number.isSafeInteger(reserved) || line.quantity > onHand - reserved) {
        throw new HttpsError('failed-precondition', `Not enough available stock for ${line.sku}.`);
      }
      const averageCostMinor = integer(balance.averageCostMinor ?? 0, 'Average cost', { max: Number.MAX_SAFE_INTEGER });
      if (BigInt(line.quantity) * BigInt(averageCostMinor) > BigInt(Number.MAX_SAFE_INTEGER)) {
        throw new HttpsError('failed-precondition', 'Cost of goods exceeds supported precision.');
      }
      const after = onHand - line.quantity;
      const value = BigInt(after) * BigInt(averageCostMinor);
      if (value > BigInt(Number.MAX_SAFE_INTEGER)) throw new HttpsError('failed-precondition', 'Inventory value exceeds supported precision.');
      confirmedLines.push({ ...line, costUnitMinor: averageCostMinor,
        lineCostMinor: line.quantity * averageCostMinor,
        grossProfitMinor: line.totalMinor - line.quantity * averageCostMinor });
      movements.push({ balanceRef: balanceRefs[index], productId: line.productId, warehouseId,
        before: onHand, quantity: line.quantity, after, reserved,
        averageCostMinor, valueMinor: Number(value) });
    }
    const movementRefs = movements.map(() => db.collection('stock_movements').doc());
    for (let index = 0; index < movements.length; index++) {
      const movement = movements[index];
      transaction.update(movement.balanceRef, {
        onHand: movement.after, reserved: movement.reserved,
        averageCostMinor: movement.averageCostMinor,
        inventoryValueMinor: movement.valueMinor,
        updatedBy: request.auth.uid, updatedAt: FieldValue.serverTimestamp(),
      });
      transaction.create(movementRefs[index], {
        productId: movement.productId, warehouseId: movement.warehouseId,
        type: 'sale', previousQuantity: movement.before,
        quantityChanged: -movement.quantity, newQuantity: movement.after,
        unitCostMinor: movement.averageCostMinor, currency: 'USD',
        invoiceId, userId: request.auth.uid, reason: `Confirmed ${invoice.number}`,
        createdAt: FieldValue.serverTimestamp(),
      });
    }
    const costOfGoodsMinor = sumMinor(confirmedLines.map((line) => line.lineCostMinor), 'Cost of goods');
    const grossProfitMinor = convertMinor(invoice.totalMinor, invoice.exchangeRateMicros)
      - costOfGoodsMinor;
    const paid = invoice.amountPaidMinor;
    const status = paid >= invoice.totalMinor ? 'Paid' : paid > 0 ? 'Partially Paid' : 'Unpaid';
    transaction.update(invoiceRef, {
      items: confirmedLines, status, stockConfirmed: true,
      confirmedBy: request.auth.uid, confirmedAt: FieldValue.serverTimestamp(),
      costOfGoodsMinor, grossProfitMinor,
      remainingMinor: invoice.totalMinor - paid,
      updatedBy: request.auth.uid, updatedAt: FieldValue.serverTimestamp(),
    });
    if (customerRef) transaction.update(customerRef, {
      accountsReceivableMinor: priorReceivable + invoice.totalMinor - paid,
      updatedAt: FieldValue.serverTimestamp(), updatedBy: request.auth.uid,
    });
    return { duplicate: false, invoiceId, status, costOfGoodsMinor, grossProfitMinor };
  });
});

export const recordCustomerPayment = callable(['administrator', 'manager', 'sales', 'accountant'], async (request) => {
  const invoiceId = text(request.data?.invoiceId, 'Invoice');
  const idempotencyKey = idempotency(request.data?.idempotencyKey, 'Payment key');
  const amountMinor = integer(request.data?.amountMinor, 'Payment amount', { min: 1 });
  const paymentMethod = text(request.data?.paymentMethod, 'Payment method', 40);
  const attachment = documentAttachmentFields(
    request.data ?? {}, 'customer_payment_documents', idempotencyKey,
  );
  const db = getFirestore();
  const invoiceRef = db.collection('sales_invoices').doc(invoiceId);
  const paymentRef = db.collection('customer_payments').doc(idempotencyKey);
  return db.runTransaction(async (transaction) => {
    const prior = await transaction.get(paymentRef);
    if (prior.exists) {
      if (prior.data().invoiceId !== invoiceId || prior.data().amountMinor !== amountMinor) {
        throw new HttpsError('already-exists', 'Payment key was already used for a different payment.');
      }
      return { duplicate: true, paymentId: idempotencyKey };
    }
    const snapshot = await transaction.get(invoiceRef);
    if (!snapshot.exists) throw new HttpsError('not-found', 'Invoice not found.');
    const invoice = snapshot.data();
    if (!invoice.stockConfirmed || ['Cancelled', 'Draft'].includes(invoice.status)) {
      throw new HttpsError('failed-precondition', 'Payment requires a confirmed invoice.');
    }
    const remaining = Math.max(0, invoice.totalMinor - invoice.amountPaidMinor);
    if (amountMinor > remaining) throw new HttpsError('failed-precondition', 'Payment exceeds the invoice balance.');
    const paid = invoice.amountPaidMinor + amountMinor;
    const status = paid === invoice.totalMinor ? 'Paid' : 'Partially Paid';
    const customerRef = invoice.customerId ? db.collection('customers').doc(invoice.customerId) : null;
    const customerSnapshot = customerRef ? await transaction.get(customerRef) : null;
    transaction.create(paymentRef, {
      invoiceId, invoiceNumber: invoice.number, customerId: invoice.customerId,
      customerName: invoice.customerName, amountMinor, currency: invoice.currency,
      exchangeRateMicros: invoice.exchangeRateMicros, paymentMethod,
      reference: typeof request.data.reference === 'string' ? request.data.reference.slice(0, 120) : '',
      notes: typeof request.data.notes === 'string' ? request.data.notes.slice(0, 2000) : '',
      ...attachment,
      paymentDate: FieldValue.serverTimestamp(), createdBy: request.auth.uid,
      createdAt: FieldValue.serverTimestamp(),
    });
    transaction.update(invoiceRef, { amountPaidMinor: paid,
      remainingMinor: invoice.totalMinor - paid, status,
      updatedBy: request.auth.uid, updatedAt: FieldValue.serverTimestamp() });
    if (customerRef) transaction.update(customerRef, {
      accountsReceivableMinor: Math.max(0, (customerSnapshot.data().accountsReceivableMinor ?? remaining) - amountMinor),
      updatedBy: request.auth.uid, updatedAt: FieldValue.serverTimestamp(),
    });
    return { paymentId: paymentRef.id, remainingMinor: invoice.totalMinor - paid, status };
  });
});

export const cancelSalesInvoice = callable(['administrator', 'manager'], async (request) => {
  const invoiceId = text(request.data?.invoiceId, 'Invoice');
  const reason = text(request.data?.reason, 'Cancellation reason', 300);
  const db = getFirestore();
  const invoiceRef = db.collection('sales_invoices').doc(invoiceId);
  return db.runTransaction(async (transaction) => {
    const invoiceSnapshot = await transaction.get(invoiceRef);
    if (!invoiceSnapshot.exists) throw new HttpsError('not-found', 'Invoice not found.');
    const invoice = invoiceSnapshot.data();
    if (invoice.status === 'Cancelled') return { duplicate: true, invoiceId };
    const customerRef = invoice.customerId ? db.collection('customers').doc(invoice.customerId) : null;
    const balanceRefs = invoice.stockConfirmed
      ? invoice.items.map((line) => db.collection('inventory_balances').doc(`${invoice.warehouseId ?? 'default'}_${line.productId}`)) : [];
    const customerSnapshot = customerRef ? await transaction.get(customerRef) : null;
    const balanceSnapshots = [];
    for (const ref of balanceRefs) balanceSnapshots.push(await transaction.get(ref));
    const movements = [];
    if (invoice.stockConfirmed) {
      for (let index = 0; index < invoice.items.length; index++) {
        const line = invoice.items[index];
        const balance = balanceSnapshots[index].exists ? balanceSnapshots[index].data() : null;
        if (!balance) throw new HttpsError('failed-precondition', 'Inventory balance is missing for a reversal.');
        const before = balance.onHand;
        const reserved = balance.reserved ?? 0;
        const avg = balance.averageCostMinor ?? 0;
        const after = before + line.quantity;
        if (!Number.isSafeInteger(before) || !Number.isSafeInteger(line.quantity) || after > Number.MAX_SAFE_INTEGER) {
          throw new HttpsError('failed-precondition', 'Reversal quantity exceeds supported precision.');
        }
        const nextAvg = weightedAverageCost(before, avg, line.quantity, line.costUnitMinor).averageCostMinor;
        const value = BigInt(after) * BigInt(nextAvg);
        if (value > BigInt(Number.MAX_SAFE_INTEGER)) throw new HttpsError('failed-precondition', 'Inventory value exceeds supported precision.');
        movements.push({ ref: balanceRefs[index], line, before, after, reserved,
          averageCostMinor: nextAvg, valueMinor: Number(value) });
      }
    }
    const movementRefs = movements.map(() => db.collection('stock_movements').doc());
    for (let index = 0; index < movements.length; index++) {
      const movement = movements[index];
      transaction.update(movement.ref, { onHand: movement.after,
        reserved: movement.reserved, averageCostMinor: movement.averageCostMinor,
        inventoryValueMinor: movement.valueMinor,
        updatedBy: request.auth.uid, updatedAt: FieldValue.serverTimestamp() });
      transaction.create(movementRefs[index], {
        productId: movement.line.productId, warehouseId: invoice.warehouseId ?? 'default',
        type: 'sale_reversal', previousQuantity: movement.before,
        quantityChanged: movement.line.quantity, newQuantity: movement.after,
        unitCostMinor: movement.line.costUnitMinor, currency: 'USD', invoiceId,
        userId: request.auth.uid, reason, createdAt: FieldValue.serverTimestamp(),
      });
    }
    const paid = invoice.amountPaidMinor ?? 0;
    if (customerRef && invoice.stockConfirmed) {
      transaction.update(customerRef, {
        accountsReceivableMinor: Math.max(0,
          (customerSnapshot.data().accountsReceivableMinor ?? invoice.remainingMinor) - (invoice.remainingMinor ?? 0)),
        creditBalanceMinor: (customerSnapshot.data().creditBalanceMinor ?? 0) + paid,
        updatedBy: request.auth.uid, updatedAt: FieldValue.serverTimestamp(),
      });
    }
    transaction.update(invoiceRef, {
      status: 'Cancelled', cancellationReason: reason,
      stockReversed: invoice.stockConfirmed === true,
      reversalMovementIds: movementRefs.map((ref) => ref.id),
      cancelledBy: request.auth.uid, cancelledAt: FieldValue.serverTimestamp(),
      updatedBy: request.auth.uid, updatedAt: FieldValue.serverTimestamp(),
    });
    return { duplicate: false, invoiceId, stockReversed: invoice.stockConfirmed === true,
      customerCreditMinor: paid };
  });
});

export const recordCustomerRefund = callable(paymentRoles, async (request) => {
  const customerId = text(request.data?.customerId, 'Customer');
  const amountMinor = integer(request.data?.amountMinor, 'Refund amount', { min: 1 });
  const method = text(request.data?.paymentMethod, 'Payment method', 40);
  const idempotencyKey = idempotency(request.data?.idempotencyKey, 'Refund key');
  const db = getFirestore();
  const customerRef = db.collection('customers').doc(customerId);
  const refundRef = db.collection('customer_refunds').doc(idempotencyKey);
  return db.runTransaction(async (transaction) => {
    const prior = await transaction.get(refundRef);
    if (prior.exists) {
      if (prior.data().customerId !== customerId || prior.data().amountMinor !== amountMinor) {
        throw new HttpsError('already-exists', 'Refund key was already used for a different refund.');
      }
      return { duplicate: true, refundId: idempotencyKey };
    }
    const snapshot = await transaction.get(customerRef);
    if (!snapshot.exists) throw new HttpsError('not-found', 'Customer not found.');
    const currency = snapshot.data().currency ?? 'USD';
    if ((request.data.currency ?? currency) !== currency) {
      throw new HttpsError('failed-precondition', 'Refund currency must match the customer account currency.');
    }
    const credit = snapshot.data().creditBalanceMinor ?? 0;
    if (amountMinor > credit) throw new HttpsError('failed-precondition', 'Refund exceeds the customer credit balance.');
    transaction.create(refundRef, {
      customerId, customerName: snapshot.data().name,
      amountMinor, currency,
      paymentMethod: method,
      reference: typeof request.data.reference === 'string' ? request.data.reference.slice(0, 120) : '',
      notes: typeof request.data.notes === 'string' ? request.data.notes.slice(0, 2000) : '',
      createdBy: request.auth.uid, refundedAt: FieldValue.serverTimestamp(),
    });
    transaction.update(customerRef, { creditBalanceMinor: credit - amountMinor,
      updatedBy: request.auth.uid, updatedAt: FieldValue.serverTimestamp() });
    return { refundId: refundRef.id, creditBalanceMinor: credit - amountMinor };
  });
});

const expenseCategories = new Set([
  'Shipping', 'Customs', 'Transportation', 'Storage', 'Packaging',
  'Maintenance', 'Rent', 'Salaries', 'Marketing', 'Other',
]);
const paymentMethods = new Set(['Cash', 'Bank Transfer', 'Credit Card', 'Online Payment', 'Other']);

export const createExpense = callable(['administrator', 'manager', 'accountant'], async (request) => {
  const input = request.data ?? {};
  const key = idempotency(input.idempotencyKey, 'Expense key');
  const category = text(input.category, 'Category', 60);
  if (!expenseCategories.has(category)) throw new HttpsError('invalid-argument', 'Expense category is unsupported.');
  const description = text(input.description, 'Description', 300);
  const amountMinor = integer(input.amountMinor, 'Amount', { min: 1 });
  const currency = text(input.currency, 'Currency', 3).toUpperCase();
  if (!supportedCurrencies.has(currency)) throw new HttpsError('invalid-argument', 'Currency is unsupported.');
  const exchangeRateMicros = integer(input.exchangeRateMicros, 'Exchange rate', { min: 1, max: 1_000_000_000 });
  const paymentMethod = text(input.paymentMethod, 'Payment method', 40);
  if (!paymentMethods.has(paymentMethod)) throw new HttpsError('invalid-argument', 'Payment method is unsupported.');
  const expenseDate = input.expenseDate ? new Date(input.expenseDate) : new Date();
  if (Number.isNaN(expenseDate.getTime())) throw new HttpsError('invalid-argument', 'Expense date is invalid.');
  const purchaseOrderId = typeof input.purchaseOrderId === 'string' && input.purchaseOrderId.trim()
    ? input.purchaseOrderId.trim() : null;
  const shipmentId = typeof input.shipmentId === 'string' && input.shipmentId.trim()
    ? input.shipmentId.trim() : null;
  const alreadyIncludedInLandedCost = input.alreadyIncludedInLandedCost === true;
  if (alreadyIncludedInLandedCost && !purchaseOrderId && !shipmentId) {
    throw new HttpsError('invalid-argument', 'Link the purchase order or shipment when excluding a cost already capitalized.');
  }
  const notes = typeof input.notes === 'string' ? input.notes.slice(0, 2000) : '';
  const attachment = documentAttachmentFields(input, 'expense_documents', key);
  const db = getFirestore();
  const expenseRef = db.collection('expenses').doc(key);
  const purchaseRef = purchaseOrderId ? db.collection('purchase_orders').doc(purchaseOrderId) : null;
  const shipmentRef = shipmentId ? db.collection('shipments').doc(shipmentId) : null;
  const amountUsdMinor = convertMinor(amountMinor, exchangeRateMicros);
  return db.runTransaction(async (transaction) => {
    const prior = await transaction.get(expenseRef);
    if (prior.exists) {
      const existing = prior.data();
      if (existing.amountMinor !== amountMinor || existing.currency !== currency ||
          existing.category !== category || existing.description !== description ||
          existing.paymentMethod !== paymentMethod || existing.exchangeRateMicros !== exchangeRateMicros ||
          existing.purchaseOrderId !== purchaseOrderId || existing.shipmentId !== shipmentId ||
          existing.alreadyIncludedInLandedCost !== alreadyIncludedInLandedCost) {
        throw new HttpsError('already-exists', 'Expense key was already used for a different expense.');
      }
      return { duplicate: true, expenseId: key };
    }
    const purchaseSnapshot = purchaseRef ? await transaction.get(purchaseRef) : null;
    const shipmentSnapshot = shipmentRef ? await transaction.get(shipmentRef) : null;
    if (purchaseRef && !purchaseSnapshot.exists) throw new HttpsError('not-found', 'Linked purchase order was not found.');
    if (shipmentRef && !shipmentSnapshot.exists) throw new HttpsError('not-found', 'Linked shipment was not found.');
    transaction.create(expenseRef, {
      category, description, amountMinor, amountUsdMinor, currency, exchangeRateMicros,
      expenseDate, paymentMethod, purchaseOrderId, shipmentId,
      alreadyIncludedInLandedCost, notes, ...attachment,
      createdBy: request.auth.uid, createdAt: FieldValue.serverTimestamp(),
      updatedBy: request.auth.uid, updatedAt: FieldValue.serverTimestamp(),
    });
    return { duplicate: false, expenseId: key, amountUsdMinor };
  });
});

export const saveWarehouse = callable(['administrator', 'manager'], async (request) => {
  const input = request.data ?? {};
  const name = text(input.name, 'Warehouse name', 120);
  const code = text(input.code, 'Warehouse code', 24).toUpperCase();
  if (!/^[A-Z0-9_-]+$/.test(code)) throw new HttpsError('invalid-argument', 'Warehouse code may contain letters, numbers, hyphens, and underscores.');
  const address = typeof input.address === 'string' ? input.address.slice(0, 500).trim() : '';
  const active = input.active !== false;
  const id = input.warehouseId == null ? null : text(input.warehouseId, 'Warehouse ID', 80);
  if (id && !/^[A-Za-z0-9_-]+$/.test(id)) throw new HttpsError('invalid-argument', 'Warehouse ID is invalid.');
  const db = getFirestore();
  const warehouseRef = id ? db.collection('warehouses').doc(id) : db.collection('warehouses').doc();
  return db.runTransaction(async (transaction) => {
    const prior = await transaction.get(warehouseRef);
    const matches = await transaction.get(db.collection('warehouses').where('code', '==', code));
    if (matches.docs.some((doc) => doc.id !== warehouseRef.id)) {
      throw new HttpsError('already-exists', 'Warehouse code is already in use.');
    }
    const fields = {
      name, code, address, active,
      updatedBy: request.auth.uid, updatedAt: FieldValue.serverTimestamp(),
    };
    if (!prior.exists) {
      fields.createdBy = request.auth.uid;
      fields.createdAt = FieldValue.serverTimestamp();
    }
    transaction.set(warehouseRef, fields, { merge: true });
    return { warehouseId: warehouseRef.id, active };
  });
});

export const saveBusinessSettings = callable(['administrator'], async (request) => {
  const input = request.data ?? {};
  const businessName = text(input.businessName, 'Business name', 120);
  const currency = text(input.defaultCurrency ?? 'USD', 'Default currency', 3).toUpperCase();
  if (!supportedCurrencies.has(currency)) throw new HttpsError('invalid-argument', 'Default currency is unsupported.');
  const language = input.language ?? 'en';
  if (!['en', 'ar'].includes(language)) throw new HttpsError('invalid-argument', 'Language must be English or Arabic.');
  const invoiceNumberPrefix = text(input.invoiceNumberPrefix ?? 'INV', 'Invoice prefix', 12).toUpperCase();
  const purchaseOrderNumberPrefix = text(input.purchaseOrderNumberPrefix ?? 'PO', 'Purchase order prefix', 12).toUpperCase();
  if (!/^[A-Z0-9_-]{1,12}$/.test(invoiceNumberPrefix) ||
      !/^[A-Z0-9_-]{1,12}$/.test(purchaseOrderNumberPrefix)) {
    throw new HttpsError('invalid-argument', 'Document prefixes must use 1–12 letters, numbers, dashes, or underscores.');
  }
  const defaultTaxRateBps = integer(input.defaultTaxRateBps ?? 0, 'Default tax rate', { max: 100_000 });
  const logoPath = input.logoPath ?? '';
  if (typeof logoPath !== 'string' ||
      (logoPath !== '' && !/^business_assets\/[A-Za-z0-9_-]{1,150}\.(jpg|jpeg|png)$/.test(logoPath))) {
    throw new HttpsError('invalid-argument', 'Business logo path is invalid.');
  }
  const exchangeRatesMicros = { USD: 1_000_000 };
  if (input.exchangeRatesMicros != null &&
      (typeof input.exchangeRatesMicros !== 'object' || Array.isArray(input.exchangeRatesMicros))) {
    throw new HttpsError('invalid-argument', 'Exchange rates must be a currency map.');
  }
  for (const [code, value] of Object.entries(input.exchangeRatesMicros ?? {})) {
    if (!supportedCurrencies.has(code)) throw new HttpsError('invalid-argument', `Exchange rate currency ${code} is unsupported.`);
    if (code === 'USD' && value !== 1_000_000) throw new HttpsError('invalid-argument', 'USD must use the 1.0 base rate.');
    exchangeRatesMicros[code] = integer(value, `${code} exchange rate`, { min: 1, max: 1_000_000_000 });
  }
  const email = typeof input.email === 'string' ? input.email.trim().slice(0, 200) : '';
  if (email && !/^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(email)) {
    throw new HttpsError('invalid-argument', 'Business email is invalid.');
  }
  const data = {
    businessName, address: typeof input.address === 'string' ? input.address.slice(0, 500) : '',
    phone: typeof input.phone === 'string' ? input.phone.slice(0, 60) : '',
    email, taxRegistrationNumber: typeof input.taxRegistrationNumber === 'string'
      ? input.taxRegistrationNumber.slice(0, 120) : '',
    defaultCurrency: currency,
    invoiceNumberPrefix,
    purchaseOrderNumberPrefix,
    defaultTaxRateBps,
    logoPath,
    exchangeRatesMicros,
    language,
    defaultPaymentTerms: typeof input.defaultPaymentTerms === 'string'
      ? input.defaultPaymentTerms.slice(0, 300) : '',
    lowStockThreshold: integer(input.lowStockThreshold ?? 0, 'Low stock threshold', { max: MAX_QUANTITY }),
    active: true, updatedBy: request.auth.uid, updatedAt: FieldValue.serverTimestamp(),
  };
  const ref = getFirestore().collection('settings').doc('business_profile');
  await getFirestore().runTransaction(async (transaction) => {
    const prior = await transaction.get(ref);
    if (!prior.exists) {
      data.createdBy = request.auth.uid;
      data.createdAt = FieldValue.serverTimestamp();
    }
    transaction.set(ref, data, { merge: true });
  });
  return { saved: true };
});

async function saveDocumentAttachment(request, collection, idField, folder) {
  const documentId = text(request.data?.[idField], 'Document', 128);
  if (!/^[A-Za-z0-9_-]+$/.test(documentId)) {
    throw new HttpsError('invalid-argument', 'Document ID is invalid.');
  }
  const { attachmentPath, attachmentName } = documentAttachmentFields(
    request.data ?? {}, folder, documentId,
  );
  if (!attachmentPath) throw new HttpsError('invalid-argument', 'Attachment path is invalid.');
  const ref = getFirestore().collection(collection).doc(documentId);
  const snapshot = await ref.get();
  if (!snapshot.exists) throw new HttpsError('not-found', 'Document not found.');
  await ref.update({
    attachmentPath,
    attachmentName,
    updatedBy: request.auth.uid,
    updatedAt: FieldValue.serverTimestamp(),
  });
  return { saved: true };
}

function documentAttachmentFields(input, folder, documentId) {
  const rawPath = input.attachmentPath;
  const rawName = input.attachmentName;
  if ((rawPath == null || rawPath === '') && (rawName == null || rawName === '')) return {};
  const attachmentPath = text(rawPath, 'Attachment path', 240);
  const attachmentName = text(rawName, 'Attachment name', 180);
  if (!new RegExp(`^${folder}/${documentId}/[0-9]{10,20}\\.(pdf|jpg|jpeg|png|webp)$`).test(attachmentPath)) {
    throw new HttpsError('invalid-argument', 'Attachment path is invalid.');
  }
  return { attachmentPath, attachmentName };
}

export const savePurchaseOrderAttachment = callable(purchasingRoles, (request) =>
  saveDocumentAttachment(request, 'purchase_orders', 'orderId', 'purchase_documents'),
);

export const saveSalesInvoiceAttachment = callable(
  ['administrator', 'manager', 'sales'],
  (request) => saveDocumentAttachment(
    request, 'sales_invoices', 'invoiceId', 'invoice_documents',
  ),
);

export const saveSupplierPaymentAttachment = callable(paymentRoles, (request) =>
  saveDocumentAttachment(
    request, 'supplier_payments', 'paymentId', 'supplier_payment_documents',
  ),
);

export const saveCustomerPaymentAttachment = callable(
  ['administrator', 'manager', 'sales', 'accountant'],
  (request) => saveDocumentAttachment(
    request, 'customer_payments', 'paymentId', 'customer_payment_documents',
  ),
);

export const saveGoodsReceiptAttachment = callable(receivingRoles, (request) =>
  saveDocumentAttachment(
    request, 'goods_receipts', 'receiptId', 'goods_receipt_documents',
  ),
);

export const saveExpenseAttachment = callable(
  ['administrator', 'manager', 'accountant'],
  (request) => saveDocumentAttachment(
    request, 'expenses', 'expenseId', 'expense_documents',
  ),
);
